import Foundation

/// Something the journal stores: identified by a stable string, filed into a monthly
/// iCloud bucket, and merged by "most recently changed wins".
protocol JournalRecord: Codable, Identifiable, Hashable, Sendable where ID == String {
    /// Decides the monthly iCloud bucket and the sort order. Must be the same on
    /// every device for the same record.
    var bucketDate: Date { get }
    /// Whether this copy should replace `other` when merging.
    func isNewer(than other: Self) -> Bool
}

/// A collection of records kept in a local file and mirrored to the iCloud
/// key-value store, one key per month.
///
/// The local file is the durable copy. The key-value store is capped at 1 MB, so
/// only recent months are mirrored; older records stay in the file.
@MainActor
final class SyncedRecords<Record: JournalRecord> {
    private(set) var items: [Record] = []

    private let fileName: String
    private let cloudKeyPrefix: String
    private let cloud = NSUbiquitousKeyValueStore.default
    private static var cloudMonthsKept: Int { 12 }

    init(fileName: String, cloudKeyPrefix: String) {
        self.fileName = fileName
        self.cloudKeyPrefix = cloudKeyPrefix
        loadLocal()
        mergeFromCloud()
    }

    // MARK: Mutations

    /// Stores a record, replacing an older copy of the same record.
    func save(_ record: Record) {
        upsert([record])
        pushToCloud(monthOf: record.bucketDate)
        saveLocal()
    }

    /// Adds new records and keeps the most recently changed copy of existing ones.
    /// Returns whether anything changed.
    @discardableResult
    private func upsert(_ incoming: [Record]) -> Bool {
        var byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        for record in incoming {
            if let existing = byID[record.id], !record.isNewer(than: existing) {
                continue
            }
            byID[record.id] = record
            changed = true
        }
        if changed {
            items = byID.values.sorted { $0.bucketDate < $1.bucketDate }
        }
        return changed
    }

    // MARK: Local file

    private var fileURL: URL? {
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        let directory = base.appendingPathComponent("IDIN", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(fileName)
    }

    private func loadLocal() {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([Record].self, from: data) else { return }
        upsert(stored)
    }

    private func saveLocal() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: iCloud mirror

    /// Buckets are cut in UTC so every device files a record under the same key,
    /// whatever its time zone.
    private static var bucketCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private func cloudKey(for date: Date) -> String {
        let parts = Self.bucketCalendar.dateComponents([.year, .month], from: date)
        return String(format: "%@%04d-%02d", cloudKeyPrefix, parts.year ?? 0, parts.month ?? 0)
    }

    /// Oldest month key still mirrored to iCloud.
    private var oldestMirroredKey: String {
        let cutoff = Self.bucketCalendar.date(byAdding: .month, value: -Self.cloudMonthsKept, to: Date()) ?? Date()
        return cloudKey(for: cutoff)
    }

    private func cloudBuckets() -> [String: [Record]] {
        cloud.dictionaryRepresentation
            .filter { $0.key.hasPrefix(cloudKeyPrefix) }
            .compactMapValues { value in
                (value as? Data).flatMap { try? JSONDecoder().decode([Record].self, from: $0) }
            }
    }

    /// Folds in what the other device wrote. Returns whether anything changed locally.
    @discardableResult
    func mergeFromCloud() -> Bool {
        let buckets = cloudBuckets()
        let changed = upsert(buckets.values.flatMap { $0 })
        if changed {
            saveLocal()
        }

        // Two devices rewriting the same month at once means the later write wins and
        // the other's record (or its newer copy) drops out of iCloud. Each device
        // still has it locally, so put back anything the cloud copy lacks.
        let oldestKept = oldestMirroredKey
        let localBuckets = Dictionary(grouping: items) { cloudKey(for: $0.bucketDate) }
        var repaired = false
        for (key, local) in localBuckets where key >= oldestKept {
            let cloudByID = Dictionary(
                (buckets[key] ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { a, _ in a }
            )
            let cloudIsBehind = local.contains { record in
                guard let remote = cloudByID[record.id] else { return true }
                return record.isNewer(than: remote)
            }
            if cloudIsBehind {
                writeBucket(key)
                repaired = true
            }
        }
        if repaired { cloud.synchronize() }
        return changed
    }

    private func writeBucket(_ key: String) {
        let bucket = items.filter { cloudKey(for: $0.bucketDate) == key }
        if let data = try? JSONEncoder().encode(bucket) {
            cloud.set(data, forKey: key)
        }
    }

    /// Rewrites the month bucket that contains `date` and drops buckets that have
    /// aged out of the mirrored window.
    private func pushToCloud(monthOf date: Date) {
        // Fold in whatever the other device wrote first, so this write doesn't drop it.
        upsert(cloudBuckets().values.flatMap { $0 })
        writeBucket(cloudKey(for: date))

        let oldestKept = oldestMirroredKey
        for key in cloud.dictionaryRepresentation.keys
        where key.hasPrefix(cloudKeyPrefix) && key < oldestKept {
            cloud.removeObject(forKey: key)
        }

        cloud.synchronize()
    }
}
