import EventKit
import Observation

/// Calendar access and event writing. A finished task becomes one EKEvent.
@MainActor
@Observable
public final class CalendarManager {
    private let store = EKEventStore()

    /// Calendars the user is allowed to write into.
    public private(set) var calendars: [EKCalendar] = []
    public private(set) var accessDenied = false

    public init() {}

    /// Identifier of the calendar to use when the user has not chosen one yet.
    public var defaultCalendarID: String? {
        store.defaultCalendarForNewEvents?.calendarIdentifier ?? calendars.first?.calendarIdentifier
    }

    public func requestAccess() async {
        do {
            if try await store.requestFullAccessToEvents() {
                reloadCalendars()
                accessDenied = false
            } else {
                accessDenied = true
            }
        } catch {
            accessDenied = true
        }
    }

    /// Resolves a calendar by identifier, then by title, then the system default.
    ///
    /// The title step matters for cross-device sync: calendar identifiers are local to
    /// each device, so a task started on the iPhone and finished on the Mac would
    /// otherwise land in the Mac's default calendar instead of the one chosen.
    public func calendar(id: String, title: String? = nil) -> EKCalendar? {
        if let byID = calendars.first(where: { $0.calendarIdentifier == id }) {
            return byID
        }
        if let title, !title.isEmpty,
           let byTitle = calendars.first(where: { $0.title == title }) {
            return byTitle
        }
        return store.defaultCalendarForNewEvents
    }

    /// Writes a finished task into the calendar it was started with, and into IDIN's
    /// own journal.
    public func createEvent(
        title: String,
        start: Date,
        end: Date,
        calendarID: String,
        calendarTitle: String? = nil
    ) throws {
        let calendar = calendar(id: calendarID, title: calendarTitle)

        // The journal is written first so IDIN keeps the session even if the external
        // calendar refuses it. A retry after a failure updates the same entry.
        TaskJournal.shared.record(
            title: title,
            start: start,
            end: end,
            calendarTitle: calendar?.title ?? calendarTitle
        )

        guard let calendar else {
            throw CalendarError.noWritableCalendar
        }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = max(end, start)
        event.calendar = calendar
        try store.save(event, span: .thisEvent)
    }

    private func reloadCalendars() {
        calendars = store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public enum CalendarError: LocalizedError {
        case noWritableCalendar

        public var errorDescription: String? {
            switch self {
            case .noWritableCalendar: "No writable calendar is available."
            }
        }
    }
}
