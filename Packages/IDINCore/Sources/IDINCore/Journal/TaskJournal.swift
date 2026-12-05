import Foundation
import Observation

/// One finished session in IDIN's own calendar.
public struct JournalEntry: JournalRecord {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    /// Title of the external calendar the session was also written to, if any.
    public var calendarTitle: String?
    /// Free-form details the user adds after the session has finished.
    public var notes: String?
    /// When the entry was last changed. Decides which copy wins when the two devices
    /// disagree; optional so entries written before notes existed still decode.
    public var updatedAt: Date?

    public init(title: String, start: Date, end: Date, calendarTitle: String? = nil) {
        self.id = Self.makeID(title: title, start: start)
        self.title = title
        self.start = start
        self.end = max(end, start)
        self.calendarTitle = calendarTitle
        self.updatedAt = Date()
    }

    public var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }

    var bucketDate: Date { start }

    func isNewer(than other: JournalEntry) -> Bool {
        let mine = updatedAt ?? .distantPast
        let theirs = other.updatedAt ?? .distantPast
        if mine != theirs { return mine > theirs }
        return end > other.end
    }

    /// Derived from the session itself rather than random, so a retried save or the
    /// same session arriving from the other device collapses into a single entry.
    static func makeID(title: String, start: Date) -> String {
        "\(Int64((start.timeIntervalSince1970 * 1000).rounded()))|\(title)"
    }
}

/// A free-form note the user attaches to a calendar day, optionally with a time range.
/// A day can hold any number of notes.
public struct DayNote: JournalRecord {
    public var id: String
    /// The day as `yyyy-MM-dd` in the user's calendar, so both devices address the
    /// same day the same way.
    public var day: String
    /// Short heading shown in the collapsed row. Optional so notes written before
    /// titles existed still decode; those fall back to the first line of `text`.
    public var title: String?
    /// Body of the note; may be empty when the title says it all.
    public var text: String
    /// Set when the user deletes the note; the record stays so the deletion wins
    /// over an older copy on the other device.
    public var deleted: Bool?
    /// Optional time range on that day, e.g. a meeting the user wants to log.
    public var start: Date?
    public var end: Date?
    public var updatedAt: Date

    init(day: Date, title: String, text: String, start: Date?, end: Date?, calendar: Calendar) {
        self.id = UUID().uuidString
        self.day = Self.makeDayKey(for: day, calendar: calendar)
        self.title = title
        self.text = text
        self.start = start
        self.end = end
        self.updatedAt = Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, day, title, text, deleted, start, end, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        // The first version kept one note per day and used the day as the identifier.
        day = try container.decodeIfPresent(String.self, forKey: .day) ?? id
        title = try container.decodeIfPresent(String.self, forKey: .title)
        text = try container.decode(String.self, forKey: .text)
        deleted = try container.decodeIfPresent(Bool.self, forKey: .deleted)
        start = try container.decodeIfPresent(Date.self, forKey: .start)
        end = try container.decodeIfPresent(Date.self, forKey: .end)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    /// Deleted explicitly, or (for notes from before titles existed) emptied out.
    public var isDeleted: Bool {
        deleted == true || ((title ?? "").isEmpty && text.isEmpty)
    }

    /// The heading to show: the title, or the first line of the body for old notes.
    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return text.components(separatedBy: .newlines).first { !$0.isEmpty } ?? ""
    }

    /// Body without the line that is already shown as the title.
    public var displayBody: String {
        if let title, !title.isEmpty { return text }
        return text.components(separatedBy: .newlines)
            .drop { $0.isEmpty }
            .dropFirst()
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether a time range was set.
    public var isTimed: Bool { start != nil }

    /// Start of the note's day in the given calendar.
    public func date(calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Noon UTC of the day, so every device files the note under the same month
    /// regardless of time zone.
    var bucketDate: Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .distantPast }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 12
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return utc.date(from: components) ?? .distantPast
    }

    func isNewer(than other: DayNote) -> Bool {
        updatedAt > other.updatedAt
    }

    static func makeDayKey(for day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// IDIN's internal calendar: every finished session is recorded here in addition to
/// the user's EventKit calendar (iCloud, Google, …), and the user can attach a note
/// to any day.
///
/// Both collections live in local files and are mirrored to iCloud so the Mac and
/// the iPhone see the same journal; see `SyncedRecords`.
@MainActor
@Observable
public final class TaskJournal {
    public static let shared = TaskJournal()

    /// All recorded sessions, oldest first.
    public private(set) var entries: [JournalEntry] = []
    /// Notes attached to days, oldest first. Deleted notes are kept with empty text.
    public private(set) var dayNotes: [DayNote] = []

    private let entryStore = SyncedRecords<JournalEntry>(fileName: "journal.json", cloudKeyPrefix: "idin_journal_")
    private let noteStore = SyncedRecords<DayNote>(fileName: "daynotes.json", cloudKeyPrefix: "idin_daynotes_")

    private init() {
        publish()

        // `queue: .main` guarantees main-thread delivery, so hopping back onto the
        // main actor without an await is safe here.
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                TaskJournal.shared.mergeFromCloud()
            }
        }
    }

    /// Copies the stores' state into the observed properties.
    private func publish() {
        entries = entryStore.items
        dayNotes = noteStore.items
    }

    // MARK: Recording

    /// Records a finished session. Recording the same session again (same title and
    /// start) updates it instead of adding a duplicate.
    public func record(title: String, start: Date, end: Date, calendarTitle: String? = nil) {
        var entry = JournalEntry(title: title, start: start, end: end, calendarTitle: calendarTitle)
        // Keep details already added to this session.
        entry.notes = entries.first { $0.id == entry.id }?.notes
        entryStore.save(entry)
        publish()
    }

    /// Saves the details the user added to a finished session.
    public func updateNotes(_ notes: String, for id: JournalEntry.ID) {
        guard var entry = entries.first(where: { $0.id == id }) else { return }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.notes = trimmed.isEmpty ? nil : trimmed
        entry.updatedAt = Date()
        entryStore.save(entry)
        publish()
    }

    /// Adds a note to a day. Nothing is stored when the title is blank.
    public func addDayNote(title: String, text: String, start: Date? = nil, end: Date? = nil, on day: Date, calendar: Calendar = .current) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var note = DayNote(
            day: day,
            title: title,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            start: start,
            end: end,
            calendar: calendar
        )
        Self.normalizeTimes(&note)
        noteStore.save(note)
        publish()
    }

    /// Rewrites an existing note, moving it to `day` if that differs from where it was.
    public func updateDayNote(
        id: DayNote.ID,
        day: Date,
        title: String,
        text: String,
        start: Date?,
        end: Date?,
        calendar: Calendar = .current
    ) {
        guard var note = dayNotes.first(where: { $0.id == id }) else { return }
        note.day = DayNote.makeDayKey(for: day, calendar: calendar)
        note.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        note.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        note.start = start
        note.end = end
        note.updatedAt = Date()
        Self.normalizeTimes(&note)
        noteStore.save(note)
        publish()
    }

    public func deleteDayNote(id: DayNote.ID) {
        guard var note = dayNotes.first(where: { $0.id == id }) else { return }
        note.deleted = true
        note.updatedAt = Date()
        noteStore.save(note)
        publish()
    }

    /// An end without a start makes no sense, and an end before the start is clamped.
    private static func normalizeTimes(_ note: inout DayNote) {
        guard let start = note.start else {
            note.end = nil
            return
        }
        if let end = note.end {
            note.end = max(end, start)
        }
    }

    // MARK: Queries

    /// Sessions that started on the given day, in chronological order.
    public func entries(on day: Date, calendar: Calendar = .current) -> [JournalEntry] {
        entries.filter { calendar.isDate($0.start, inSameDayAs: day) }
    }

    /// The notes on the given day: untimed ones first, then by start time.
    public func dayNotes(on day: Date, calendar: Calendar = .current) -> [DayNote] {
        let key = DayNote.makeDayKey(for: day, calendar: calendar)
        return dayNotes
            .filter { $0.day == key && !$0.isDeleted }
            .sorted { a, b in
                switch (a.start, b.start) {
                case (nil, nil): a.updatedAt < b.updatedAt
                case (nil, _): true
                case (_, nil): false
                case (let x?, let y?): x < y
                }
            }
    }

    /// Sessions and notes whose text contains the query, newest day first.
    public func search(_ query: String, calendar: Calendar = .current) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        let entryHits = entries
            .filter {
                $0.title.localizedCaseInsensitiveContains(needle)
                    || ($0.notes?.localizedCaseInsensitiveContains(needle) ?? false)
            }
            .map { SearchHit.entry($0) }
        let noteHits = dayNotes
            .filter {
                !$0.isDeleted
                    && ($0.displayTitle.localizedCaseInsensitiveContains(needle)
                        || $0.text.localizedCaseInsensitiveContains(needle))
            }
            .map { SearchHit.note($0) }

        return (entryHits + noteHits).sorted { $0.sortDate(calendar: calendar) > $1.sortDate(calendar: calendar) }
    }

    public enum SearchHit: Identifiable {
        case entry(JournalEntry)
        case note(DayNote)

        public var id: String {
            switch self {
            case .entry(let entry): "entry:\(entry.id)"
            case .note(let note): "note:\(note.id)"
            }
        }

        /// The day the hit belongs to, for grouping and for jumping to it.
        public func day(calendar: Calendar = .current) -> Date {
            switch self {
            case .entry(let entry): calendar.startOfDay(for: entry.start)
            case .note(let note): note.date(calendar: calendar) ?? .distantPast
            }
        }

        func sortDate(calendar: Calendar) -> Date {
            switch self {
            case .entry(let entry): entry.start
            case .note(let note): note.start ?? note.date(calendar: calendar) ?? .distantPast
            }
        }
    }

    /// Start-of-day dates that have a session or a note, for marking the month grid.
    public func activeDays(calendar: Calendar = .current) -> Set<Date> {
        var days = Set(entries.map { calendar.startOfDay(for: $0.start) })
        for note in dayNotes where !note.isDeleted {
            if let day = note.date(calendar: calendar) {
                days.insert(calendar.startOfDay(for: day))
            }
        }
        return days
    }

    /// Pulls the latest iCloud state. Change notifications are not delivered while an
    /// app is suspended, so call this when the journal comes on screen.
    public func refresh() {
        NSUbiquitousKeyValueStore.default.synchronize()
        mergeFromCloud()
    }

    private func mergeFromCloud() {
        entryStore.mergeFromCloud()
        noteStore.mergeFromCloud()
        publish()
    }
}
