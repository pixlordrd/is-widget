import SwiftUI

/// Prominent call-to-action styling: a solid, filled button on both platforms.
///
/// `useGlass` is kept for API stability but no longer switches to Liquid Glass — the
/// Mac widget moved to a solid, opaque look where a glass button reads as washed out.
struct ProminentActionStyle: ViewModifier {
    let useGlass: Bool

    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent)
    }
}

extension View {
    func prominentAction(useGlass: Bool) -> some View {
        modifier(ProminentActionStyle(useGlass: useGlass))
    }
}
