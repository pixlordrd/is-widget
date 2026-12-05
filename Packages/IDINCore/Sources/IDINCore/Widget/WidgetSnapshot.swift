import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What the Home Screen widget needs to draw itself.
///
/// The widget extension has no iCloud access of its own, so the app copies the bits
/// it cares about into the shared App Group every time the running task changes.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Running: Codable, Equatable, Sendable {
        public var text: String
        public var startTime: Date

        public init(text: String, startTime: Date) {
            self.text = text
            self.startTime = startTime
        }
    }

    /// The session being timed right now, if any.
    public var running: Running?
    /// Titles of recently finished tasks, newest first — offered as one-tap starts.
    public var recentTitles: [String]
    /// When `running` was last started or stopped, as far as the app knew.
    public var decidedAt: Date?

    public init(running: Running? = nil, recentTitles: [String] = [], decidedAt: Date? = nil) {
        self.running = running
        self.recentTitles = recentTitles
        self.decidedAt = decidedAt
    }

    /// This snapshot, corrected by whatever iCloud says if that is newer.
    ///
    /// The app only publishes while it is awake, so a task started or finished on the
    /// Mac would otherwise not reach the widget until IDIN is next opened. The widget
    /// extension reads the shared iCloud key itself whenever it refreshes; when that
    /// read comes back empty or older, the app's snapshot stands.
    public func correctedFromCloud() -> WidgetSnapshot {
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()

        let cloud = SharedRunningState(data: store.data(forKey: SharedRunningState.cloudKey))
        guard let cloudTime = cloud.decidedAt, cloudTime > (decidedAt ?? .distantPast) else {
            return self
        }

        var corrected = self
        corrected.running = cloud.task.map { Running(text: $0.text, startTime: $0.startTime) }
        corrected.decidedAt = cloudTime
        return corrected
    }

    public static let empty = WidgetSnapshot()

    /// Must match the App Group in the iOS app's and the widget extension's entitlements.
    public static let appGroupID = "group.PIXLORD.idin-iOS"
    /// How many recent tasks the largest widget can show.
    public static let recentLimit = 4

    private static let key = "idin_widgetSnapshot"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    /// The last snapshot the app published, or an empty one before the first launch.
    public static func load() -> WidgetSnapshot {
        guard let data = defaults?.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }

    /// Stores the snapshot. Returns whether it differs from what was there before.
    @discardableResult
    func save() -> Bool {
        guard let defaults = Self.defaults, self != Self.load(),
              let data = try? JSONEncoder().encode(self) else {
            return false
        }
        defaults.set(data, forKey: Self.key)
        return true
    }
}

/// Keeps the Home Screen widget in step with the app.
@MainActor
public enum WidgetBridge {
    /// Publishes the current state and asks WidgetKit to redraw — only when something
    /// the widget shows has actually changed, since reloads are budgeted by the system.
    ///
    /// Takes the state as arguments instead of reading `SyncManager.shared`, because
    /// `SyncManager` calls this while it is still initializing.
    public static func publish(running: RunningTask?, decidedAt: Date?, lastTaskText: String?) {
        #if os(iOS) && canImport(WidgetKit)
        let snapshot = WidgetSnapshot(
            running: running.map { .init(text: $0.text, startTime: $0.startTime) },
            recentTitles: recentTitles(lastTaskText: lastTaskText),
            decidedAt: decidedAt
        )
        if snapshot.save() {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }

    /// Distinct titles, newest first: the last finished task, then the journal.
    private static func recentTitles(lastTaskText: String?) -> [String] {
        var titles: [String] = []
        var seen = Set<String>()

        func add(_ raw: String?) {
            guard let raw else { return }
            let title = RunningTask.normalizedTitle(raw)
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { return }
            titles.append(title)
        }

        add(lastTaskText)
        for entry in TaskJournal.shared.entries.reversed() {
            if titles.count >= WidgetSnapshot.recentLimit { break }
            add(entry.title)
        }
        return Array(titles.prefix(WidgetSnapshot.recentLimit))
    }
}
