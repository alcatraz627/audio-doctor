import AppKit
import SwiftUI

/// How things move, in one place: two speeds, one curve, one spring.
/// With Reduce Motion on, every one of them is instant.
enum Motion {
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// A press, a hover, a value changing in place.
    static var fast: Animation? { still ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.13) }
    /// A section opening, a card or a word arriving.
    static var slow: Animation? { still ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.26) }
    /// Anything that travels: a row to a new rank, a box to a new place.
    static var move: Animation? { still ? nil : .spring(response: 0.3, dampingFraction: 0.85) }
}

/// A button that gives a little under the finger.
struct PressStyle: ButtonStyle {
    var depth: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? depth : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.fast, value: configuration.isPressed)
    }
}

/// A soft light on the row under the pointer, reaching a little past its edges.
private struct Wash: ViewModifier {
    let lit: Bool
    let tint: Color
    let reach: CGFloat

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                .fill(tint.opacity(lit ? 1 : 0))
                .padding(.horizontal, -reach)
        )
        .animation(Motion.fast, value: lit)
    }
}

extension View {
    func wash(_ lit: Bool, tint: Color = Theme.well, reach: CGFloat = 0) -> some View {
        modifier(Wash(lit: lit, tint: tint, reach: reach))
    }
}
