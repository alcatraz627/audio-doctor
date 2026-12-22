import AppKit
import ClaudeMacKit
import SwiftUI

/// The picture behind the app's name: a strip of sound, as tall as the volume.
/// It breathes slowly when the Mac is quiet and dances while an app plays or
/// records. The bars under the pointer jump up, like strings being plucked.
struct LevelBars: NSViewRepresentable {
    @ObservedObject var model: DoctorModel

    func makeNSView(context: Context) -> LevelBarsView { LevelBarsView() }
    func updateNSView(_ v: LevelBarsView, context: Context) {
        v.show(volume: model.outputMuted ? 0 : Double(model.outputVolume ?? 0.4),
               busy: model.snapshot.clients.contains { $0.isPlaying || $0.isRecording })
    }
}

final class LevelBarsView: SettingsKit.BannerView {
    private var bars: [CALayer] = []
    private var volume = 0.4, busy = false
    private var last: CGPoint?
    private let step: CGFloat = 5

    func show(volume v: Double, busy b: Bool) {
        guard v != volume || b != busy else { return }
        let restart = b != busy
        (volume, busy) = (v, b)
        refresh(restart: restart)
    }

    /// Uneven like a real recording, and the same every time.
    private func shape(_ i: Int) -> CGFloat {
        let x = Double(i)
        return CGFloat(0.55 + 0.25 * sin(x * 0.55) + 0.20 * sin(x * 1.7 + 1))
    }
    private func height(_ i: Int) -> CGFloat { max(3, bounds.height * shape(i) * (0.14 + 0.76 * CGFloat(min(max(volume, 0), 1)))) }

    override func place() {
        let n = Int(bounds.width / step) + 1
        while bars.count < n { let b = CALayer(); stage.addSublayer(b); bars.append(b) }
        while bars.count > n { bars.removeLast().removeFromSuperlayer() }
        let from = NSColor(Theme.teal), to = NSColor(Theme.indigo)
        for (i, b) in bars.enumerated() {
            b.position = CGPoint(x: (CGFloat(i) + 0.5) * step, y: bounds.midY)
            b.bounds = CGRect(x: 0, y: 0, width: step * 0.52, height: height(i))
            b.cornerRadius = step * 0.26
            b.backgroundColor = (from.blended(withFraction: CGFloat(i) / CGFloat(max(n - 1, 1)), of: to) ?? from).cgColor
            b.opacity = 0.34
        }
    }

    override func move() {
        for (i, b) in bars.enumerated() {
            let a = CABasicAnimation(keyPath: "transform.scale.y")
            (a.fromValue, a.toValue) = (busy ? 0.35 : 0.8, busy ? 1.15 : 1.05)
            a.duration = (busy ? 0.45 : 2.6) * (1 + 0.5 * Double(shape(i * 3)))
            a.timeOffset = Double(i) * (busy ? 0.17 : 0.12)
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            (a.autoreverses, a.repeatCount, a.isRemovedOnCompletion) = (true, .infinity, false)
            b.add(a, forKey: "breathe")
        }
    }

    override func pointer(at point: CGPoint?) {
        if let point { last = point }
        let reach: CGFloat = 44
        for (i, b) in bars.enumerated() {
            let near = point.map { max(0, 1 - abs(b.position.x - $0.x) / reach) } ?? 0
            let lift = near * near * (3 - 2 * near)
            CATransaction.begin()
            CATransaction.setAnimationDuration(point == nil ? 0.5 + Double(abs(b.position.x - (last?.x ?? 0)) / 300) : 0.14)
            b.bounds.size.height = height(i) + (bounds.height * 0.92 - height(i)) * lift
            b.opacity = Float(0.34 + 0.5 * lift)
            CATransaction.commit()
        }
    }
}
