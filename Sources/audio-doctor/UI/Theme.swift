import AppKit
import SwiftUI

/// The app's visual vocabulary in one place: spacing, corner radii, surfaces,
/// type and the brand gradient. Every view takes its measurements from here,
/// so spacing stays consistent and dark and light both read well.
enum Theme {
    // Spacing scale. Nothing in the UI uses a number off this scale.
    static var xs: CGFloat { 4.pt }
    static var s: CGFloat { 8.pt }
    static var m: CGFloat { 12.pt }
    static var l: CGFloat { 16.pt }

    static var radius: CGFloat { 12.pt }
    static var smallRadius: CGFloat { 8.pt }

    /// The teal-to-indigo of the app icon, used for anything "live and healthy".
    static let brand = LinearGradient(colors: [Color(red: 0.13, green: 0.78, blue: 0.72), Color(red: 0.36, green: 0.42, blue: 0.95)],
                                      startPoint: .leading, endPoint: .trailing)
    static let teal = Color(red: 0.13, green: 0.74, blue: 0.69)
    /// Teal for words, darker on a white card.
    static let tealInk = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(red: 0.13, green: 0.74, blue: 0.69, alpha: 1) : NSColor(red: 0, green: 0.48, blue: 0.45, alpha: 1)
    })
    static let indigo = Color(red: 0.40, green: 0.45, blue: 0.96)

    /// An opaque backdrop, for the few places that must not show the desktop.
    /// The panel and the window use the translucent `VisualEffect` instead.
    static let surface = Color(nsColor: .windowBackgroundColor)
    /// A card on the translucent backdrop: near-solid, so its text reads on any
    /// wallpaper while the backdrop around it shows through.
    static let card = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.16, alpha: 0.94) : NSColor(white: 1, alpha: 0.92)
    })
    static let stroke = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.09) : NSColor(white: 0, alpha: 0.08)
    })
    /// A recessed well inside a card (meters, tracks).
    static let well = Color.primary.opacity(0.07)

    /// Words that matter less than what they stand beside and still have to be read: a
    /// label, a scale, a time. The system's third shade is for marks nobody needs to read.
    static let quiet = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.62) : NSColor(white: 0, alpha: 0.6)
    })

    /// Orange for words. The system's own is too pale to read on a white card.
    static let amber = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemOrange : NSColor(red: 0.74, green: 0.36, blue: 0, alpha: 1)
    })

    /// Yellow that shows on white as well as on black.
    static let yellow = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemYellow : NSColor(red: 0.80, green: 0.60, blue: 0, alpha: 1)
    })

    static func title(_ size: CGFloat = 13) -> Font { .system(size: size * TextSize.factor, weight: .semibold, design: .rounded) }
    static var label: Font { Font.system(size: 10.5.pt, weight: .semibold, design: .rounded) }
    static var body: Font { Font.system(size: 12.pt) }
    static var small: Font { Font.system(size: 10.5.pt) }
    static var mono: Font { Font.system(size: 10.5.pt, weight: .medium).monospacedDigit() }
}

/// A rounded card with the standard fill, hairline border and padding.
struct CardBackground: ViewModifier {
    var padding: CGFloat = Theme.m

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.stroke))
    }
}

extension View {
    func card(padding: CGFloat = Theme.m) -> some View { modifier(CardBackground(padding: padding)) }

    /// Small caps section label, e.g. OUTPUT.
    func sectionLabel() -> some View {
        font(Theme.label).foregroundStyle(Theme.quiet).tracking(0.4)
    }
}
