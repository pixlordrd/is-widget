import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

/// "What are you working on?" field plus the Start button, shared by both platforms.
public struct TaskInputView: View {
    @Binding private var text: String
    private let lastTaskText: String?
    private let compact: Bool
    private let onStart: () -> Void
    private let onReuseLast: (String) -> Void

    @FocusState private var isFocused: Bool
    /// Set by the long-press shortcut so the trailing tap doesn't also refill the field.
    @State private var didStartFromShortcut = false

    public init(
        text: Binding<String>,
        lastTaskText: String? = nil,
        compact: Bool = false,
        onStart: @escaping () -> Void,
        onReuseLast: @escaping (String) -> Void = { _ in }
    ) {
        self._text = text
        self.lastTaskText = lastTaskText
        self.compact = compact
        self.onStart = onStart
        self.onReuseLast = onReuseLast
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            if let lastTaskText, !lastTaskText.isEmpty {
                lastTaskChip(lastTaskText)
            }

            TextField(
                String(localized: "What are you working on?", bundle: Bundle.module),
                text: $text,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: compact ? 13 : 17))
            .multilineTextAlignment(compact ? .leading : .center)
            .lineLimit(2...4)
            .focused($isFocused)
            .onSubmit(start)
            // A vertical-axis field turns Return into a newline (always on iPhone),
            // so `onSubmit` never fires there and the break ended up in the calendar
            // title. Treat a trailing Return as Start; flatten pasted line breaks.
            .onChange(of: text) { _, newValue in
                guard newValue.contains(where: \.isNewline) else { return }
                let pressedReturn = newValue.last?.isNewline == true
                text = RunningTask.normalizedTitle(newValue)
                if pressedReturn { start() }
            }
            .modifier(FieldChrome(enabled: compact, isFocused: isFocused))

            Button(action: start) {
                Label {
                    Text("Start", bundle: Bundle.module)
                } icon: {
                    Image(systemName: "play.fill")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 12)
            }
            .prominentAction(useGlass: compact)
            // Green to start, red to stop — the pair reads at a glance on both screens.
            .tint(.green)
            .disabled(trimmed.isEmpty)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    /// Tapping fills the field instead of starting the task, so a stray click can't kick off
    /// the previous task. Option-click (macOS) or a long press (iOS) still starts it directly.
    private func lastTaskChip(_ lastTaskText: String) -> some View {
        Button {
            guard !didStartFromShortcut else {
                didStartFromShortcut = false
                return
            }
            #if canImport(AppKit)
            if NSEvent.modifierFlags.contains(.option) {
                startReused(lastTaskText)
                return
            }
            #endif
            fill(lastTaskText)
        } label: {
            Label {
                Text("Last: \(lastTaskText)", bundle: Bundle.module)
                    .lineLimit(1)
            } icon: {
                Image(systemName: "arrow.up.backward")
            }
            .font(.system(size: compact ? 10 : 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                didStartFromShortcut = true
                startReused(lastTaskText)
            }
        )
        .accessibilityHint(Text("Fills the field with the last task", bundle: Bundle.module))
        #if canImport(AppKit)
        .help(Text("Click to reuse · Option-click to start", bundle: Bundle.module))
        #endif
    }

    private func fill(_ value: String) {
        text = value
        isFocused = true
    }

    private func startReused(_ value: String) {
        text = value
        isFocused = false
        onReuseLast(value)
    }

    private func start() {
        guard !trimmed.isEmpty else { return }
        isFocused = false
        onStart()
    }
}

/// Gives the plain text field a visible, focusable well on the Mac widget, where it
/// otherwise reads as loose body text. The iOS screen already sits on a card.
private struct FieldChrome: ViewModifier {
    let enabled: Bool
    let isFocused: Bool

    /// Opaque text-field well — the standard text background on the Mac.
    private static var wellFill: Color {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(.secondarySystemBackground)
        #endif
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    Self.wellFill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                            lineWidth: isFocused ? 1.5 : 1
                        )
                }
                .animation(.easeOut(duration: 0.15), value: isFocused)
        } else {
            content
        }
    }
}
