import SwiftUI
import AppKit

/// Solid, opaque colours for the Mac widget. No materials or glass: the panel reads
/// the same over any wallpaper, and every colour adapts to light and dark mode.
enum WidgetPalette {
    /// Panel fill — matches the window's own background so there is no seam.
    static let panel = Color(nsColor: .windowBackgroundColor)

    /// Cards and chips sitting on the panel: one step darker in light mode, one step
    /// lighter in dark mode, always opaque.
    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.24, alpha: 1)
            : NSColor(white: 0.92, alpha: 1)
    })
}

/// Quiet capsule used behind the header's clock and calendar picker.
private struct Chip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(WidgetPalette.card, in: Capsule(style: .continuous))
    }
}

extension View {
    func widgetChip() -> some View { modifier(Chip()) }
}

/// Borderless glyph button that lights up under the pointer — the affordance the
/// system uses for toolbar-style icons.
struct HoverIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Glyph(configuration: configuration)
    }

    private struct Glyph: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .frame(width: 22, height: 22)
                .background(Circle().fill(WidgetPalette.card.opacity(isHovering ? 1 : 0)))
                .contentShape(Circle())
                .opacity(configuration.isPressed ? 0.45 : 1)
                .onHover { isHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovering)
        }
    }
}
