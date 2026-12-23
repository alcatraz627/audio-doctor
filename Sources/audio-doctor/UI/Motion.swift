import AppKit
import ClaudeMacKit
import SwiftUI

/// How things move, shared with the owner's other apps.
typealias Motion = KitMotion
typealias PressStyle = KitPressStyle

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
