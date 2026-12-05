import Foundation
import Observation

/// Real-time running-task sync between macOS and iOS via the iCloud key-value store.
///
/// Both platforms read `runningTask` directly — neither keeps its own copy of the
/// running state, so Start on one device immediately drives the other's UI.
///
/// The storage keys are intentionally the same as IDIN 1.x so an existing user's
/// running task survives the upgrade.
@MainActor
@Observable
public final class SyncManager {
    public static let shared = SyncManager()

    private enum Key {
        static let runningTask = SharedRunningState.cloudKey
        static let lastTaskText = "idin_lastTaskText"
        /// Local only: the running state this device last settled on.
        static let localState = "idin_localRunningState"
    }

    private let store = NSUbiquitousKeyValueStore.default
    private let local = UserDefaults.standard

    /// The task currently being tracked on any of the user's devices.
    public private(set) var runningTask: RunningTask?

    /// Title of the most recently finished task, offered as a one-tap restart.
    public private(set) var lastTaskText: String?

    /// When the current running state (started or stopped) was decided, if known.
    @ObservationIgnored private var decidedAt: Date?

    private init() {
        loadTask()

        // `queue: .main` guarantees main-thread delivery, so hopping back onto the
        // main actor without an await is safe here.
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                SyncManager.shared.handleExternalChange()
            }
        }

        store.synchronize()
    }

    // MARK: Mutations

    /// Starts tracking a task and publishes it to the user's other devices.
    public func start(_ text: String, calendarID: String, calendarTitle: String? = nil) {
        let trimmed = RunningTask.normalizedTitle(text)
        guard !trimmed.isEmpty else { return }

        let task = RunningTask(
            text: trimmed,
            startTime: Date(),
            calendarIdentifier: calendarID,
            calendarTitle: calendarTitle
        )
        guard write(.running(task)) else { return }
        store.synchronize()
        holdForUpload()
        decidedAt = task.startTime
        runningTask = task
        publishToWidgets()
    }

    /// Stops tracking and returns the finished task so the caller can write it to a calendar.
    @discardableResult
    public func finish() -> RunningTask? {
        guard let task = runningTask else { return nil }

        let now = Date()
        store.set(task.text, forKey: Key.lastTaskText)
        write(.stopped(at: now))
        store.synchronize()
        holdForUpload()

        decidedAt = now
        runningTask = nil
        lastTaskText = task.text
        publishToWidgets()
        return task
    }

    /// Clears the running task without recording it — used when the user discards a session.
    public func cancel() {
        let now = Date()
        write(.stopped(at: now))
        store.synchronize()
        holdForUpload()
        decidedAt = now
        runningTask = nil
        publishToWidgets()
    }

    // MARK: Loading

    /// Re-reads the store. Only assigns on change so SwiftUI does not refresh needlessly.
    public func loadTask() {
        let state = reconcile()
        let stored = state.task
        decidedAt = state.decidedAt

        if stored != runningTask {
            runningTask = stored
        }

        let storedLast = store.string(forKey: Key.lastTaskText)
        if storedLast != lastTaskText {
            lastTaskText = storedLast
        }

        publishToWidgets()
    }

    // MARK: Shared state

    /// Puts a state into iCloud and remembers it as this device's own.
    @discardableResult
    private func write(_ state: SharedRunningState) -> Bool {
        guard let data = state.data else { return false }
        store.set(data, forKey: Key.runningTask)
        local.set(data, forKey: Key.localState)
        return true
    }

    /// Keeps the app awake for a few seconds after a change so iCloud can take it.
    ///
    /// A widget button or a notification action wakes the app in the background and
    /// iOS suspends it again the moment the action returns — before the change has
    /// left the phone. The other device then only heard about it the next time the
    /// app was opened.
    private func holdForUpload() {
        #if os(iOS)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "IDIN iCloud sync") { expired in
            guard !expired else { return }
            // The activity lasts as long as this block; nudge iCloud a few times.
            for pause in [0.5, 1.5, 2.0, 4.0] {
                Thread.sleep(forTimeInterval: pause)
                NSUbiquitousKeyValueStore.default.synchronize()
            }
        }
        #endif
    }

    /// Decides between what iCloud holds and what this device last settled on.
    ///
    /// Normally iCloud wins. But when its state is provably older than ours — a late
    /// write from the other device — ours is put back, which also repairs iCloud for
    /// every other device.
    private func reconcile() -> SharedRunningState {
        let cloud = SharedRunningState(data: store.data(forKey: Key.runningTask))

        guard let remembered = local.data(forKey: Key.localState) else {
            remember(cloud)
            return cloud
        }

        let mine = SharedRunningState(data: remembered)
        if mine == cloud { return cloud }

        if let cloudTime = cloud.decidedAt, let myTime = mine.decidedAt, cloudTime < myTime {
            write(mine)
            store.synchronize()
            return mine
        }

        remember(cloud)
        return cloud
    }

    private func remember(_ state: SharedRunningState) {
        if let data = state.data {
            local.set(data, forKey: Key.localState)
        } else {
            local.removeObject(forKey: Key.localState)
        }
    }

    /// Mirrors the state into the Home Screen widget. Cheap when nothing changed.
    private func publishToWidgets() {
        WidgetBridge.publish(running: runningTask, decidedAt: decidedAt, lastTaskText: lastTaskText)
    }

    /// Pulls the latest iCloud state. Call whenever the app comes to the foreground:
    /// change notifications are not delivered while an app is suspended, so a task
    /// started or finished on the other device must be picked up here.
    public func refresh() {
        store.synchronize()
        loadTask()
    }

    private func handleExternalChange() {
        refresh()
    }
}

/// What the shared `idin_runningTask` key says.
///
/// iCloud delivers writes in the order they *reach the server*, not the order
/// they were made, so a "finished" written on the iPhone can arrive after a newer
/// "started" from the Mac and wipe it. Every state therefore carries the moment it
/// was decided — a task's start time, or the time it was stopped — and a device
/// refuses anything older than what it already has.
///
/// Stopping writes a small marker instead of removing the key, because a removal
/// cannot carry a time. IDIN 2.3 and older fail to decode the marker as a task and
/// treat it as "nothing running", which is exactly what it means.
enum SharedRunningState: Equatable, Sendable {
    /// The iCloud key every IDIN version shares.
    static let cloudKey = "idin_runningTask"

    case running(RunningTask)
    /// `nil` when the key is simply absent (never set, or removed by an older IDIN).
    case stopped(at: Date?)

    private struct StopMarker: Codable {
        var stoppedAt: Date
    }

    init(data: Data?) {
        guard let data else {
            self = .stopped(at: nil)
            return
        }
        if let task = try? JSONDecoder().decode(RunningTask.self, from: data) {
            self = .running(task)
        } else {
            self = .stopped(at: (try? JSONDecoder().decode(StopMarker.self, from: data))?.stoppedAt)
        }
    }

    var data: Data? {
        switch self {
        case .running(let task): try? JSONEncoder().encode(task)
        case .stopped(let date?): try? JSONEncoder().encode(StopMarker(stoppedAt: date))
        case .stopped(nil): nil
        }
    }

    var task: RunningTask? {
        if case .running(let task) = self { task } else { nil }
    }

    /// When this state was decided, if known.
    var decidedAt: Date? {
        switch self {
        case .running(let task): task.startTime
        case .stopped(let date): date
        }
    }
}
