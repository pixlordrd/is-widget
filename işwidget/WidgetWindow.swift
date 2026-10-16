import SwiftUI
import AppKit

/// Turns the app's window into a floating, borderless mini widget that stays
/// visible across Spaces and full-screen apps.
struct WidgetWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let probe = WindowProbeView()
        probe.onAttach = { $0.setupAsWidgetWindow() }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Reports the window as soon as the view joins the hierarchy — no polling or delays.
private final class WindowProbeView: NSView {
    var onAttach: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { onAttach?(window) }
    }
}

extension NSWindow {
    /// Marks the floating widget window so the app delegate can tell it apart from
    /// the About window.
    static let widgetIdentifier = NSUserInterfaceItemIdentifier("idin-widget")

    func setupAsWidgetWindow() {
        identifier = Self.widgetIdentifier
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        styleMask.insert(.fullSizeContentView)
        styleMask.remove(.resizable)
        // Minimize stays available, but instead of the Dock it sends the widget behind
        // the other windows — the menu bar timer and the reminder keep it in mind.
        styleMask.insert(.miniaturizable)
        // Solid, opaque window: the system draws the rounded corners and shadow, and
        // the SwiftUI panel paints the same colour on top, so nothing shows through.
        isOpaque = true
        backgroundColor = .windowBackgroundColor
        hasShadow = true
        if let minimize = standardWindowButton(.miniaturizeButton) {
            minimize.isHidden = false
            // Skip the Dock genie entirely; go straight behind.
            minimize.target = self
            minimize.action = #selector(sendWidgetBehind)
        }
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    /// Drops out of the floating level and behind every other window, handing focus
    /// back to whatever app was in use.
    @objc func sendWidgetBehind() {
        level = .normal
        orderBack(nil)
        NSApp.deactivate()
    }

    /// Back on top of everything, as when the widget is called up again.
    func bringWidgetToFront() {
        level = .floating
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }
}
