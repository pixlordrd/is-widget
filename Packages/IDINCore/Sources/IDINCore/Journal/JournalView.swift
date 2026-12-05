import SwiftUI

/// IDIN's own calendar: a month grid marking the days with sessions or notes, and
/// the selected day's notes and sessions underneath. A search field at the top finds
/// sessions and notes by text. Shared by both platforms.
public struct JournalView: View {
    private let journal = TaskJournal.shared
    private let calendar = Calendar.current

    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var displayedMonth = Calendar.current.startOfMonth(for: .now)
    @State private var searchText = ""
    /// What the editor sheet is open for.
    @State private var editing: EditorTarget?
    /// Notes currently showing their body; rows start collapsed.
    @State private var expandedNotes: Set<DayNote.ID> = []

    private enum EditorTarget: Identifiable {
        case entry(JournalEntry)
        case newNote(Date)
        case note(DayNote)

        var id: String {
            switch self {
            case .entry(let entry): "entry:\(entry.id)"
            case .newNote(let day): "new:\(day.timeIntervalSinceReferenceDate)"
            case .note(let note): "note:\(note.id)"
            }
        }
    }

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                searchField

                if isSearching {
                    searchResults
                } else {
                    MonthGrid(
                        month: $displayedMonth,
                        selectedDay: $selectedDay,
                        activeDays: journal.activeDays(calendar: calendar),
                        // Pressing the day that is already selected adds a note to it.
                        onReselect: { day in editing = .newNote(day) }
                    )
                    dayDetail
                }
            }
            .padding(16)
        }
        .navigationTitle(Text("Journal", bundle: Bundle.module))
        .onAppear { journal.refresh() }
        .sheet(item: $editing) { target in
            switch target {
            case .entry(let entry):
                EntryDetailsEditor(entry: entry) { notes in
                    journal.updateNotes(notes, for: entry.id)
                }
            case .newNote(let day):
                DayNoteEditor(day: day, note: nil, calendar: calendar) { newDay, title, text, start, end in
                    journal.addDayNote(title: title, text: text, start: start, end: end, on: newDay, calendar: calendar)
                    if !calendar.isDate(newDay, inSameDayAs: day) { show(newDay) }
                } onDelete: {}
            case .note(let note):
                let noteDay = note.date(calendar: calendar) ?? selectedDay
                DayNoteEditor(day: noteDay, note: note, calendar: calendar) { newDay, title, text, start, end in
                    journal.updateDayNote(id: note.id, day: newDay, title: title, text: text, start: start, end: end, calendar: calendar)
                    // Follow the note to its new day so the change is visible at once.
                    if !calendar.isDate(newDay, inSameDayAs: noteDay) { show(newDay) }
                } onDelete: {
                    journal.deleteDayNote(id: note.id)
                }
            }
        }
    }

    // MARK: Search

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(text: $searchText) {
                Text("Search sessions and notes", bundle: Bundle.module)
            }
            .textFieldStyle(.plain)
            #if os(iOS)
            .autocorrectionDisabled()
            #endif
            if isSearching {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search", bundle: Bundle.module))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var searchResults: some View {
        let hits = journal.search(searchText, calendar: calendar)
        // Group by day, newest day first; `search` already returns hits newest first.
        let groups = Dictionary(grouping: hits) { $0.day(calendar: calendar) }
            .sorted { $0.key > $1.key }

        return VStack(alignment: .leading, spacing: 14) {
            if hits.isEmpty {
                Text("No matches.", bundle: Bundle.module)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            }
            ForEach(groups, id: \.key) { day, dayHits in
                VStack(alignment: .leading, spacing: 8) {
                    Button { show(day) } label: {
                        Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    ForEach(dayHits) { hit in
                        switch hit {
                        case .entry(let entry):
                            Button { editing = .entry(entry) } label: { EntryRow(entry: entry) }
                                .buttonStyle(.plain)
                        case .note(let note):
                            noteRow(note)
                        }
                    }
                }
            }
        }
    }

    /// Leaves search and opens the given day in the grid.
    private func show(_ day: Date) {
        selectedDay = day
        displayedMonth = calendar.startOfMonth(for: day)
        searchText = ""
    }

    // MARK: Day

    private var dayDetail: some View {
        let entries = journal.entries(on: selectedDay, calendar: calendar)
        let notes = journal.dayNotes(on: selectedDay, calendar: calendar)
        let total = entries.reduce(0) { $0 + $1.duration }

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedDay, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.headline)
                Spacer()
                if !entries.isEmpty {
                    Text(Self.durationText(total))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.tint)
                }
            }

            // Notes
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionHeader(Text("Notes", bundle: Bundle.module), count: notes.count)
                    Spacer()
                    Button { editing = .newNote(selectedDay) } label: {
                        Label {
                            Text("Add note", bundle: Bundle.module)
                        } icon: {
                            Image(systemName: "plus")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                if notes.isEmpty {
                    Text("No notes on this day.", bundle: Bundle.module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(notes) { note in
                        noteRow(note)
                    }
                }
            }

            // Sessions
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(Text("Sessions", bundle: Bundle.module), count: entries.count)
                if entries.isEmpty {
                    Text("No sessions on this day.", bundle: Bundle.module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in
                        Button { editing = .entry(entry) } label: {
                            EntryRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Add or edit details", bundle: Bundle.module))
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: Text, count: Int) -> some View {
        HStack(spacing: 6) {
            title
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            if count > 0 {
                Text(count, format: .number)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary.opacity(0.6), in: Capsule())
            }
        }
    }

    /// A collapsible note: the header toggles the body, the pencil opens the editor.
    private func noteRow(_ note: DayNote) -> some View {
        NoteRow(
            note: note,
            isExpanded: expandedNotes.contains(note.id),
            onToggle: {
                withAnimation(.snappy(duration: 0.2)) {
                    if expandedNotes.contains(note.id) {
                        expandedNotes.remove(note.id)
                    } else {
                        expandedNotes.insert(note.id)
                    }
                }
            },
            onEdit: { editing = .note(note) }
        )
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        // Sessions under a minute would otherwise read as an empty string.
        Duration.seconds(max(seconds, 60))
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    /// "10:00 – 11:30", "10:00" when there is no end, or nil for an untimed note.
    static func timeText(for note: DayNote) -> String? {
        guard let start = note.start else { return nil }
        let startText = start.formatted(date: .omitted, time: .shortened)
        guard let end = note.end else { return startText }
        return "\(startText) – \(end.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Rows

private struct EntryRow: View {
    let entry: JournalEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.tint)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("\(entry.start.formatted(date: .omitted, time: .shortened)) – \(entry.end.formatted(date: .omitted, time: .shortened))")
                        .monospacedDigit()
                    if let calendarTitle = entry.calendarTitle, !calendarTitle.isEmpty {
                        Text("·").foregroundStyle(.quaternary)
                        Label(calendarTitle, systemImage: "calendar")
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if let notes = entry.notes {
                    Label(notes, systemImage: "text.alignleft")
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(3)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)

            Text(JournalView.durationText(entry.duration))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct NoteRow: View {
    let note: DayNote
    let isExpanded: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(note.displayTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(isExpanded ? nil : 1)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if let time = JournalView.timeText(for: note) {
                        Text(time)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.tint)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isExpanded ? [.isSelected] : [])
            .accessibilityHint(Text(isExpanded ? "Collapse" : "Expand", bundle: Bundle.module))

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    let body = note.displayBody
                    if !body.isEmpty {
                        Text(body)
                            .font(.callout)
                            .foregroundStyle(.primary.opacity(0.85))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Button(action: onEdit) {
                        Label {
                            Text("Edit", bundle: Bundle.module)
                        } icon: {
                            Image(systemName: "pencil")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.leading, 18)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.tint)
                .frame(width: 3)
                .padding(.vertical, 8)
                .padding(.leading, 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Editors

/// Lets the user add details to a session after it has finished.
private struct EntryDetailsEditor: View {
    let entry: JournalEntry
    let onSave: (String) -> Void

    @State private var notes: String
    @Environment(\.dismiss) private var dismiss

    init(entry: JournalEntry, onSave: @escaping (String) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _notes = State(initialValue: entry.notes ?? "")
    }

    var body: some View {
        EditorShell(
            heading: entry.title,
            subheading: "\(entry.start.formatted(.dateTime.day().month(.wide).hour().minute())) – \(entry.end.formatted(date: .omitted, time: .shortened)) · \(JournalView.durationText(entry.duration))",
            canSave: true,
            onSave: { onSave(notes); dismiss() },
            onDelete: nil
        ) {
            Text("Details", bundle: Bundle.module)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            NotesTextEditor(text: $notes, label: Text("Details", bundle: Bundle.module))
        }
    }
}

/// Creates or edits a note on a day, with an optional start and end time. The day
/// itself can be changed, which moves the note.
private struct DayNoteEditor: View {
    let note: DayNote?
    let calendar: Calendar
    let onSave: (_ day: Date, _ title: String, _ text: String, _ start: Date?, _ end: Date?) -> Void
    let onDelete: () -> Void

    @State private var day: Date
    @State private var title: String
    @State private var text: String
    @State private var isTimed: Bool
    @State private var start: Date
    @State private var hasEnd: Bool
    @State private var end: Date
    @Environment(\.dismiss) private var dismiss

    init(
        day: Date,
        note: DayNote?,
        calendar: Calendar,
        onSave: @escaping (_ day: Date, _ title: String, _ text: String, _ start: Date?, _ end: Date?) -> Void,
        onDelete: @escaping () -> Void
    ) {
        _day = State(initialValue: calendar.startOfDay(for: day))
        self.note = note
        self.calendar = calendar
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: note?.displayTitle ?? "")
        _text = State(initialValue: note?.displayBody ?? "")
        _isTimed = State(initialValue: note?.start != nil)
        // Default to the next full hour on that day, so the pickers open on something sensible.
        let defaultStart = Self.defaultStart(on: day, calendar: calendar)
        let start = note?.start ?? defaultStart
        _start = State(initialValue: start)
        _hasEnd = State(initialValue: note?.end != nil)
        _end = State(initialValue: note?.end ?? (calendar.date(byAdding: .hour, value: 1, to: start) ?? start))
    }

    var body: some View {
        EditorShell(
            // The locale's own complete-date order, e.g. "Tuesday, November 17, 2026".
            heading: day.formatted(date: .complete, time: .omitted),
            subheading: nil,
            canSave: !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onSave: {
                onSave(day, title, text, isTimed ? start : nil, isTimed && hasEnd ? max(end, start) : nil)
                dismiss()
            },
            onDelete: note == nil ? nil : { onDelete(); dismiss() }
        ) {
            fieldLabel(Text("Title", bundle: Bundle.module))
            TextField(text: $title) {
                Text("What is this note about?", bundle: Bundle.module)
            }
            .textFieldStyle(.plain)
            .font(.body.weight(.medium))
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            DatePicker(selection: $day, displayedComponents: .date) {
                Text("Day", bundle: Bundle.module)
            }
            .font(.callout)
            .padding(.top, 4)

            Toggle(isOn: $isTimed.animation()) {
                Text("Set a time", bundle: Bundle.module)
            }
            .font(.callout)

            if isTimed {
                DatePicker(selection: $start, displayedComponents: .hourAndMinute) {
                    Text("Start time", bundle: Bundle.module)
                }
                Toggle(isOn: $hasEnd.animation()) {
                    Text("Set an end time", bundle: Bundle.module)
                }
                .font(.callout)
                if hasEnd {
                    DatePicker(selection: $end, in: start..., displayedComponents: .hourAndMinute) {
                        Text("End time", bundle: Bundle.module)
                    }
                }
            }

            fieldLabel(Text("Note", bundle: Bundle.module))
                .padding(.top, 4)
            NotesTextEditor(text: $text, label: Text("Note", bundle: Bundle.module))
        }
        // Moving the note to another day carries its times along.
        .onChange(of: day) { _, newValue in
            let pinned = calendar.startOfDay(for: newValue)
            if pinned != day { day = pinned }
            start = Self.pin(start, to: pinned, calendar: calendar)
            end = Self.pin(end, to: pinned, calendar: calendar)
        }
        // Time pickers only change the time of day; keep the date pinned to the chosen day.
        .onChange(of: start) { _, newValue in
            start = Self.pin(newValue, to: day, calendar: calendar)
            if end < start { end = start }
        }
        .onChange(of: end) { _, newValue in
            end = Self.pin(newValue, to: day, calendar: calendar)
        }
    }

    private func fieldLabel(_ text: Text) -> some View {
        text
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private static func defaultStart(on day: Date, calendar: Calendar) -> Date {
        let now = Date()
        let hour = calendar.isDateInToday(day) ? min(calendar.component(.hour, from: now) + 1, 23) : 9
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }

    private static func pin(_ time: Date, to day: Date, calendar: Calendar) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? time
    }
}

/// Common frame for the editor sheets: heading, Cancel/Save, optional Delete.
private struct EditorShell<Content: View>: View {
    let heading: String
    let subheading: String?
    let canSave: Bool
    let onSave: () -> Void
    let onDelete: (() -> Void)?
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(heading)
                            .font(.title3.weight(.semibold))
                        if let subheading {
                            Text(subheading)
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    content

                    if let onDelete {
                        Button(role: .destructive, action: onDelete) {
                            Label {
                                Text("Delete note", bundle: Bundle.module)
                            } icon: {
                                Image(systemName: "trash")
                            }
                        }
                        .buttonStyle(.borderless)
                        .padding(.top, 4)
                    }
                }
                .padding(16)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Text("Cancel", bundle: Bundle.module)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onSave) {
                        Text("Save", bundle: Bundle.module)
                    }
                    .disabled(!canSave)
                }
            }
        }
        #if os(macOS)
        .frame(width: 380, height: 440)
        #endif
    }
}

private struct NotesTextEditor: View {
    @Binding var text: String
    let label: Text

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: 140)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel(label)
    }
}

// MARK: - Month grid

private struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selectedDay: Date
    let activeDays: Set<Date>
    /// Called when the user presses the day that is already selected.
    let onReselect: (Date) -> Void

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        VStack(spacing: 10) {
            header
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 36)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Button { shiftMonth(by: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel(Text("Previous month", bundle: Bundle.module))

            Spacer()
            Text(month, format: .dateTime.month(.wide).year())
                .font(.headline)
            Spacer()

            Button { shiftMonth(by: 1) } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel(Text("Next month", bundle: Bundle.module))
        }
        .buttonStyle(.borderless)
        .overlay {
            if !calendar.isDate(month, equalTo: .now, toGranularity: .month) {
                Button {
                    month = calendar.startOfMonth(for: .now)
                    selectedDay = calendar.startOfDay(for: .now)
                } label: {
                    Text("Today", bundle: Bundle.module)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .offset(y: 20)
            }
        }
        .padding(.bottom, calendar.isDate(month, equalTo: .now, toGranularity: .month) ? 0 : 14)
    }

    private func dayCell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
        let isToday = calendar.isDateInToday(day)
        let hasSessions = activeDays.contains(day)

        return Button {
            if isSelected {
                onReselect(day)
            } else {
                selectedDay = day
            }
        } label: {
            VStack(spacing: 3) {
                Text(day, format: .dateTime.day())
                    .font(.callout.weight(isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Circle()
                    .fill(hasSessions ? AnyShapeStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint)) : AnyShapeStyle(.clear))
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shiftMonth(by value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: month) {
            month = calendar.startOfMonth(for: next)
        }
    }

    /// Very short weekday symbols, rotated so the locale's first weekday leads.
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// The month's days, padded with leading blanks so day 1 sits under its weekday.
    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: month)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: leading) + days
    }
}

private extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? startOfDay(for: date)
    }
}
