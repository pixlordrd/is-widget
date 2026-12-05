import SwiftUI
import AppKit
import EventKit
import IDINCore

struct ContentView: View {
    @Bindable var settings: AppSettings

    @State private var calendarManager = CalendarManager()
    @State private var taskText = ""
    /// Kept briefly after Done so the "Saved to calendar!" confirmation can be shown.
    @State private var savedTask: RunningTask?
    @State private var showSettings = false
    @State private var errorMessage: String?
    @State private var monitor = LongRunMonitor()
    /// Chosen once per launch, then re-rolled whenever a new session starts.
    @State private var quote = QuoteLibrary.random()
    /// Height of the (hidden) title bar the header is drawn into.
    @State private var titlebarInset: CGFloat = 0
    @AppStorage("selectedCalendarID") private var selectedCalendarID = ""

    @Environment(\.openWindow) private var openWindow

    private let sync = SyncManager.shared
    private let reminders = ReminderPreferences.shared

    var body: some View {
        VStack(spacing: 0) {
            header
                .background(settings.headerColor)
            Divider()
            content
                .padding(.top, 12)
        }
        // The header shares the title bar strip with the traffic lights, so the widget
        // doesn't waste ~40pt of empty chrome above its content.
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: 320)
        // Hug the content: without this, flexible children (the quote card's accent
        // bar) stretch to whatever height the window offers.
        .fixedSize(horizontal: false, vertical: true)
        .background(WidgetPalette.panel)
        // The header slides up into the title bar, but the window still sizes itself
        // as content + title bar, leaving an empty strip of that height at the bottom.
        // Give the title bar's height back.
        .padding(.bottom, -titlebarInset)
        // Measured once. The negative padding above changes the window's height, which
        // changes the geometry this reads — re-measuring on every change fed the value
        // back into itself and the window never stopped re-laying out (hang on Done).
        .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { inset in
            guard titlebarInset == 0, inset > 0 else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { titlebarInset = inset }
        }
        .task {
            await calendarManager.requestAccess()
            adoptDefaultCalendarIfNeeded()
            monitor.update(for: sync.runningTask)
        }
        .onChange(of: sync.runningTask) { _, task in
            monitor.update(for: task)
        }
        // Changing the threshold or switching reminders off mid-session must re-arm
        // (or disarm) the prompt — otherwise the old countdown still fires.
        .onChange(of: reminders.minutes) { _, _ in
            monitor.update(for: sync.runningTask)
        }
        .onChange(of: reminders.isEnabled) { _, _ in
            monitor.update(for: sync.runningTask)
        }
        // Persist however the sheet closes (OK, Esc, or the About link) — the edits
        // are already live on screen, so they must not vanish on the next launch.
        .sheet(isPresented: $showSettings, onDismiss: settings.save) {
            SettingsView(settings: settings)
        }
        // iCloud change notifications can lag while the app sits in the background;
        // re-read on activation so a task started/finished on the iPhone shows at once.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            sync.refresh()
        }
        // Real bindings, not `.constant`: SwiftUI writes `false` back when an alert
        // closes, and a constant that is still `true` re-presents it in a loop.
        .alert("Could not save", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(
            "Still on it?",
            isPresented: Binding(
                get: { monitor.overdueTask != nil },
                // Both buttons clear `overdueTask` themselves; dismissing here could run
                // before "Keep Going" and swallow the snooze.
                set: { _ in }
            ),
            presenting: monitor.overdueTask
        ) { task in
            Button("Keep Going") { monitor.keepGoing() }
            Button("Save & Finish") {
                monitor.dismiss()
                Task { await complete(task) }
            }
        } message: { task in
            Text("You've passed \(task.elapsedText()) on “\(task.text)”.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(settings.appName)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .layoutPriority(1)

            TimelineView(.everyMinute) { context in
                Text(context.date, style: .time)
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .widgetChip()
            }

            Spacer(minLength: 0)

            calendarMenu

            Button { openWindow(id: IDINMacApp.journalWindowID) } label: {
                Image(systemName: "calendar")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(HoverIconButtonStyle())
            .help("Journal")

            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(HoverIconButtonStyle())
            .help("Settings")
        }
        // Leading inset clears the close and minimize buttons.
        .padding(.leading, 62)
        .padding(.trailing, 12)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private var calendarMenu: some View {
        if let current = calendarManager.calendar(id: selectedCalendarID) {
            Menu {
                ForEach(calendarManager.calendars, id: \.calendarIdentifier) { calendar in
                    Button {
                        selectedCalendarID = calendar.calendarIdentifier
                    } label: {
                        if calendar.calendarIdentifier == selectedCalendarID {
                            Label(calendar.title, systemImage: "checkmark")
                        } else {
                            Text(calendar.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(nsColor: current.color))
                        .frame(width: 7, height: 7)
                    Text(current.title)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.tertiary)
                }
                .widgetChip()
            }
            // `.borderlessButton` throws away custom label decoration and draws its
            // own leading chevron; the button style keeps the chip as authored.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            // The chip is the affordance; the default focus ring draws a second,
            // mismatched outline around it on a solid header.
            .focusEffectDisabled()
            .frame(maxWidth: 112, alignment: .trailing)
            .help("Calendar for finished tasks")
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if calendarManager.accessDenied {
            accessDeniedView
        } else if calendarManager.calendars.isEmpty {
            ProgressView("Loading calendars…")
                .controlSize(.small)
                .padding(30)
        } else if let task = sync.runningTask {
            TimerView(task: task, isSaved: false, compact: true) {
                Task { await complete(task) }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        } else if let savedTask {
            TimerView(task: savedTask, isSaved: true, compact: true) {}
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        } else {
            idleView
        }
    }

    // MARK: Idle

    private var idleView: some View {
        VStack(spacing: 12) {
            quoteCard

            TaskInputView(
                text: $taskText,
                lastTaskText: sync.lastTaskText,
                compact: true,
                onStart: start,
                onReuseLast: { _ in start() }
            )
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    /// Tagline and quote share one quiet card so they read as background colour
    /// rather than competing with the task field.
    private var quoteCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "quote.opening")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.tint)

            QuoteView(quote: quote, compact: true)

            Text(Brand.tagline)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
        .padding(14)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            WidgetPalette.card,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    // MARK: Access denied

    private var accessDeniedView: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("Calendar access required").font(.headline)
            Text("Grant access in System Settings › Privacy & Security › Calendars.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(20)
    }

    // MARK: Actions

    private func start() {
        sync.start(
            taskText,
            calendarID: selectedCalendarID,
            calendarTitle: calendarManager.calendar(id: selectedCalendarID)?.title
        )
        taskText = ""
        quote = QuoteLibrary.random(excluding: quote)
    }

    /// Writes the event first, then clears the shared running state, so a calendar
    /// failure can never lose a session.
    private func complete(_ task: RunningTask) async {
        // A double-click on Done (or the reminder's Save & Finish racing it) would
        // otherwise write the same session to the calendar twice.
        guard sync.runningTask == task else { return }
        let calendarID = task.calendarIdentifier.isEmpty ? selectedCalendarID : task.calendarIdentifier
        do {
            try calendarManager.createEvent(
                title: task.text,
                start: task.startTime,
                end: .now,
                calendarID: calendarID,
                calendarTitle: task.calendarTitle
            )
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        sync.finish()
        savedTask = task
        try? await Task.sleep(for: .seconds(2))
        savedTask = nil
        taskText = ""
    }

    private func adoptDefaultCalendarIfNeeded() {
        let known = calendarManager.calendars.contains { $0.calendarIdentifier == selectedCalendarID }
        if !known, let fallback = calendarManager.defaultCalendarID {
            selectedCalendarID = fallback
        }
    }
}
