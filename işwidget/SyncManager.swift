import Foundation

struct RunningTaskInfo: Codable, Equatable {
    var text: String
    var startTime: Date
    var calendarIdentifier: String
}

/// Real-time task sync between macOS and iOS via iCloud KV Store.
@Observable
class SyncManager {
    // Singleton instance - tüm cihazlarda aynı instance kullanılır
    static let shared = SyncManager()
    
    private static let taskKey = "idin_runningTask"
    private static let lastTaskKey = "idin_lastTaskText"
    private let store = NSUbiquitousKeyValueStore.default

    var runningTask: RunningTaskInfo?
    var lastTaskText: String?

    private init() {
        #if DEBUG
        print("🔵 SyncManager initialized")
        print("🔵 iCloud available: \(FileManager.default.ubiquityIdentityToken != nil)")
        #endif
        
        loadTask()
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { [weak self] notification in
            #if DEBUG
            print("📡 iCloud KV Store changed externally")
            if let userInfo = notification.userInfo {
                print("Changed keys: \(userInfo)")
            }
            #endif
            self?.store.synchronize()
            self?.loadTask()
        }
        
        #if DEBUG
        print("🔵 Initial sync triggered")
        #endif
        store.synchronize()
    }

    func startTask(text: String, calendarIdentifier: String) {
        let info = RunningTaskInfo(text: text, startTime: Date(), calendarIdentifier: calendarIdentifier)
        if let data = try? JSONEncoder().encode(info) {
            store.set(data, forKey: Self.taskKey)
            let syncResult = store.synchronize()
            runningTask = info  // Local değişiklik
            #if DEBUG
            print("▶️ Task started locally: \(text)")
            print("▶️ Sync result: \(syncResult)")
            print("▶️ Data size: \(data.count) bytes")
            print("▶️ iCloud identity: \(FileManager.default.ubiquityIdentityToken?.debugDescription ?? "nil")")
            print("▶️ All store keys: \(store.dictionaryRepresentation.keys)")
            #endif
        } else {
            #if DEBUG
            print("❌ Failed to encode task info")
            #endif
        }
    }

    func stopTask() {
        #if DEBUG
        print("⏹️ Stopping task locally: \(runningTask?.text ?? "nil")")
        #endif
        
        if let text = runningTask?.text {
            store.set(text, forKey: Self.lastTaskKey)
        }
        store.removeObject(forKey: Self.taskKey)
        let syncResult = store.synchronize()
        
        #if DEBUG
        print("⏹️ Stop sync result: \(syncResult)")
        #endif
        
        // Store'dan tekrar yükle - bu hem local hem remote değişiklikleri yakalayacak
        loadTask()
    }

    private func loadTask() {
        #if DEBUG
        print("🔄 loadTask() called")
        #endif
        
        // Store'dan veriyi oku
        let newTask: RunningTaskInfo?
        if let data = store.data(forKey: Self.taskKey) {
            #if DEBUG
            print("🔄 Found data in store: \(data.count) bytes")
            #endif
            if let info = try? JSONDecoder().decode(RunningTaskInfo.self, from: data) {
                newTask = info
                #if DEBUG
                print("🔄 Successfully decoded task: \(info.text)")
                #endif
            } else {
                newTask = nil
                #if DEBUG
                print("❌ Failed to decode task data")
                if let jsonString = String(data: data, encoding: .utf8) {
                    print("❌ Raw data: \(jsonString)")
                }
                #endif
            }
        } else {
            newTask = nil
            #if DEBUG
            print("🔄 No data in store for key: \(Self.taskKey)")
            print("🔄 Available keys: \(Array(store.dictionaryRepresentation.keys))")
            #endif
        }
        
        // Sadece değişiklik varsa güncelle (gereksiz UI refresh'i önler)
        if newTask != runningTask {
            #if DEBUG
            print("🔄 Task changed: \(String(describing: runningTask?.text)) → \(String(describing: newTask?.text))")
            #endif
            runningTask = newTask
        }
        
        let newLastText = store.string(forKey: Self.lastTaskKey)
        if newLastText != lastTaskText {
            lastTaskText = newLastText
        }
    }
}
