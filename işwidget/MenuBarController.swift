import AppKit
import Observation
import IDINCore

/// Menu bar presence for the Mac app.
///
/// The status item is always there, so the widget window can be parked away and
/// brought back without a Dock round-trip. While a session runs it also shows the
/// task name scrolling past, then the elapsed time — what you are on and for how
/// long, with the window hidden.
@MainActor
final class MenuBarController: NSObject {
    /// Invoked when the person clicks the status item.
    var onToggleWindow: (() -> Void)?
    /// Invoked by the "Show IDIN" menu item — always brings the widget forward.
    var onShowWindow: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var ticker: Task<Void, Never>?

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(handleClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        observeRunningTask()
        refresh()
    }

    // MARK: Clicks

    @objc private func handleClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            presentMenu()
        } else {
            onToggleWindow?()
        }
    }

    private func presentMenu() {
        guard let statusItem else { return }

        let menu = NSMenu()
        let show = menu.addItem(
            withTitle: String(localized: "Show \(Brand.name)"),
            action: #selector(showWindow),
            keyEquivalent: ""
        )
        show.target = self

        menu.addItem(.separator())

        let quit = menu.addItem(
            withTitle: String(localized: "Quit \(Brand.name)"),
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quit.target = self

        // Attaching the menu only for this click keeps left-click free for toggling.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func showWindow() {
        // Toggling here would *hide* a widget that is already on top.
        onShowWindow?()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Contents

    /// How many characters of the task name are visible at once.
    private static let window = 12
    /// The ticker's period; one marquee step.
    private static let step: Duration = .milliseconds(250)
    /// Ticks the name stands still at either end of its scroll, and when it fits.
    private static let holdTicks = 6
    /// Ticks the elapsed time stays up before the name comes round again.
    private static let timeTicks = 24

    /// Position in the name → time cycle, restarted for every new task.
    private var tick = 0
    private var shownTask: RunningTask?

    private func refresh() {
        guard let statusItem, let button = statusItem.button else { return }

        if let task = SyncManager.shared.runningTask {
            if task != shownTask {
                shownTask = task
                tick = 0
            }
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: Brand.name)
            // Monospaced and fixed-width, so neither the scrolling name nor the
            // ticking seconds make the rest of the menu bar jump about.
            button.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            statusItem.length = 26 + CGFloat(Self.window) * 7.5
            button.title = " " + Self.display(for: task, tick: tick)
            button.toolTip = task.text
            startTicking()
        } else {
            shownTask = nil
            tick = 0
            button.image = NSImage(systemSymbolName: "clock", accessibilityDescription: Brand.name)
            button.font = .menuBarFont(ofSize: 0)
            statusItem.length = NSStatusItem.variableLength
            button.title = ""
            button.toolTip = Brand.name
            stopTicking()
        }
    }

    /// The task name scrolling past, then the elapsed time, over and over.
    private static func display(for task: RunningTask, tick: Int) -> String {
        let name = Array(task.text)
        let overflow = max(0, name.count - window)
        let nameTicks = holdTicks + overflow + (overflow > 0 ? holdTicks : 0)
        let position = tick % (nameTicks + timeTicks)

        guard position < nameTicks else {
            return elapsed(since: task.startTime)
        }

        let offset = min(max(0, position - holdTicks), overflow)
        return String(name[offset..<min(offset + window, name.count)])
    }

    /// "4:07", "1:12:30".
    private static func elapsed(since start: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(start))
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: pattern))
    }

    /// Only runs while a task does: the marquee needs a quick, steady beat.
    private func startTicking() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.step)
                guard !Task.isCancelled, let self else { return }
                self.tick += 1
                self.refresh()
            }
        }
    }

    private func stopTicking() {
        ticker?.cancel()
        ticker = nil
    }

    /// Re-arms itself after every change, which is how Observation reports a stream
    /// of updates rather than just the first one.
    private func observeRunningTask() {
        withObservationTracking {
            _ = SyncManager.shared.runningTask
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.observeRunningTask()
            }
        }
    }
}
