import Foundation

/// The task that is currently being worked on, shared across devices via iCloud.
public struct RunningTask: Codable, Equatable, Sendable {
    public var text: String
    public var startTime: Date
    public var calendarIdentifier: String
    /// Title of the chosen calendar. `calendarIdentifier` is local to each device's
    /// event store — the same iCloud calendar has a different identifier on the Mac
    /// and the iPhone — so the device that finishes the task falls back to matching
    /// by title. Optional so payloads written by IDIN 1.x still decode.
    public var calendarTitle: String?

    public init(text: String, startTime: Date, calendarIdentifier: String, calendarTitle: String? = nil) {
        self.text = text
        self.startTime = startTime
        self.calendarIdentifier = calendarIdentifier
        self.calendarTitle = calendarTitle
    }

    public func elapsed(until date: Date = Date()) -> TimeInterval {
        max(0, date.timeIntervalSince(startTime))
    }

    /// Human-readable elapsed time, e.g. "1 hr 4 min".
    public func elapsedText(until date: Date = Date()) -> String {
        Duration.seconds(elapsed(until: date))
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    /// Task titles are single-line: they become calendar event titles and must render
    /// the same in the Mac widget, the iPhone screen and the Live Activity.
    public static func normalizedTitle(_ raw: String) -> String {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
