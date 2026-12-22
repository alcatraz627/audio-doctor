import AppKit
import ClaudeMacKit
import SwiftUI

/// The picture behind the app's name: sound leaving the headphones as rings.
/// The louder the volume, the further they reach, and they come faster while an
/// app plays or records. The pointer leaves ripples of its own, as on water.
struct SoundRings: NSViewRepresentable {
    @ObservedObject var model: DoctorModel

    func makeNSView(context: Context) -> SoundRingsView { SoundRingsView() }
    func updateNSView(_ v: SoundRingsView, context: Context) {
        v.show(volume: model.outputMuted ? 0 : Double(model.outputVolume ?? 0.4),
               busy: model.snapshot.clients.contains { $0.isPlaying || $0.isRecording })
    }
}

final class SoundRingsView: SettingsKit.BannerView {
    private let rings = (0..<6).map { _ in CALayer() }
    private let ripples = (0..<8).map { _ in CALayer() }
    private var volume = 0.4, busy = false
    private var next = 0, last: CGPoint?

    override init() {
        super.init()
        for r in rings + ripples { stage.addSublayer(r) }
        ripples.forEach { $0.opacity = 0 }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(volume v: Double, busy b: Bool) {
        guard v != volume || b != busy else { return }
        (volume, busy) = (v, b)
        refresh(restart: true)
    }

    /// The icon sits as far from the left edge as from the top, at both sizes it is drawn.
    private var source: CGPoint { CGPoint(x: bounds.height / 2, y: bounds.height / 2) }
    private var start: CGFloat { bounds.height * 0.30 }
    private var reach: CGFloat { bounds.width * (0.30 + 0.70 * CGFloat(min(max(volume, 0), 1))) }

    private func size(_ ring: CALayer, _ radius: CGFloat) {
        ring.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        ring.cornerRadius = radius
    }

    override func place() {
        let from = NSColor(Theme.teal), to = NSColor(Theme.indigo)
        for (i, ring) in rings.enumerated() {
            let along = (CGFloat(i) + 0.5) / CGFloat(rings.count)
            size(ring, start + (reach - start) * along)
            ring.position = source
            ring.borderWidth = max(1.5, bounds.height * 0.03)
            ring.borderColor = (from.blended(withFraction: along, of: to) ?? from).cgColor
            ring.opacity = Float(0.42 * (1 - along))
        }
        for r in ripples {
            r.borderWidth = max(1.5, bounds.height * 0.025)
            r.borderColor = from.cgColor
        }
    }

    /// A ring growing from one size to another while it fades, starting now.
    private func spread(from a: CGFloat, to b: CGFloat, strength: Float, over seconds: Double) -> CAAnimationGroup {
        let wide = CABasicAnimation(keyPath: "bounds.size"), round = CABasicAnimation(keyPath: "cornerRadius")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        (wide.fromValue, wide.toValue) = (CGSize(width: a * 2, height: a * 2), CGSize(width: b * 2, height: b * 2))
        (round.fromValue, round.toValue) = (a, b)
        (fade.values, fade.keyTimes) = ([0, strength, 0], [0, 0.12, 1])
        let all = CAAnimationGroup()
        (all.animations, all.duration) = ([wide, round, fade], seconds)
        return all
    }

    override func move() {
        let pace = busy ? 4.0 : 13.0
        for (i, ring) in rings.enumerated() {
            let a = spread(from: start, to: reach, strength: 0.42, over: pace)
            let tint = CABasicAnimation(keyPath: "borderColor")
            effectiveAppearance.performAsCurrentDrawingAppearance {
                (tint.fromValue, tint.toValue) = (NSColor(Theme.teal).cgColor, NSColor(Theme.indigo).cgColor)
            }
            a.animations?.append(tint)
            a.timeOffset = pace * Double(i) / Double(rings.count)
            (a.repeatCount, a.isRemovedOnCompletion) = (.infinity, false)
            ring.add(a, forKey: "spread")
        }
    }

    override func pointer(at point: CGPoint?) {
        guard let point else { last = nil; return }
        if let last, hypot(point.x - last.x, point.y - last.y) < bounds.height * 0.3 { return }
        last = point
        let ripple = ripples[next]
        next = (next + 1) % ripples.count
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ripple.position = point
        CATransaction.commit()
        let a = spread(from: 2, to: bounds.height * 0.62, strength: 0.85, over: 1.1)
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ripple.add(a, forKey: "ripple")
    }
}
