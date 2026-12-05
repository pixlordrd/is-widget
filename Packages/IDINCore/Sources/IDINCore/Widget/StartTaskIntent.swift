#if canImport(AppIntents) && os(iOS)
import AppIntents
import Foundation

/// A "start this task" button on the Home Screen widget: begins timing without
/// opening the app.
///
/// A `LiveActivityIntent` on purpose — the system runs those in the app's process
/// rather than the widget extension's, which is where iCloud sync, the chosen
/// calendar and the right to raise the Live Activity live.
public struct StartTaskIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Start Task"
    public static let description = IntentDescription("Starts timing a task without opening IDIN.")

    public static let openAppWhenRun = false

    @Parameter(title: "Task")
    public var taskTitle: String

    public init() {}

    public init(taskTitle: String) {
        self.taskTitle = taskTitle
    }

    public func perform() async throws -> some IntentResult {
        let manager = await CalendarManager()
        await manager.requestAccess()

        let title = taskTitle
        let started: RunningTask? = await MainActor.run {
            let sync = SyncManager.shared
            // The widget may be behind: a task started on the Mac wins, and the
            // refresh republishes it so the widget catches up.
            sync.refresh()
            guard sync.runningTask == nil else { return nil }

            let chosen = UserDefaults.standard.string(forKey: "selectedCalendarID") ?? ""
            let calendarID = chosen.isEmpty ? (manager.defaultCalendarID ?? "") : chosen
            sync.start(
                title,
                calendarID: calendarID,
                calendarTitle: manager.calendar(id: calendarID)?.title
            )
            return sync.runningTask
        }

        guard let started else { return .result() }

        await LiveActivityController.sync(with: started)

        // With the app in the background there is no ContentView to arm the
        // "Still on it?" reminder, so do it here.
        let reminder = await MainActor.run {
            let preferences = ReminderPreferences.shared
            return (enabled: preferences.isEnabled, interval: preferences.interval, text: preferences.thresholdText)
        }
        if reminder.enabled {
            await ReminderNotifications.schedule(for: started, after: reminder.interval, thresholdText: reminder.text)
        }

        return .result()
    }
}
#endif
