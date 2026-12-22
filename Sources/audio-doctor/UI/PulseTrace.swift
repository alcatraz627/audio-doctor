import AppKit
import ClaudeMacKit
import SwiftUI

/// The heartbeat from the app's icon, drawn as a trace under the overall state.
/// Calm and teal when the sound is well, taller and in the colour of the worst
/// thing found when it is not. It draws itself once when it appears, when the
/// state changes and when the pointer comes over it, and is still otherwise.
struct PulseTrace: NSViewRepresentable {
    let severity: Severity
    /// Goes up by one each time the trace should be drawn again.
    let beat: Int

    func makeNSView(context: Context) -> PulseTraceView { PulseTraceView() }
    func updateNSView(_ v: PulseTraceView, context: Context) { v.show(severity, beat: beat) }
}

final class PulseTraceView: SettingsKit.BannerView {
    private let faint = CAShapeLayer(), bright = CAShapeLayer(), head = CALayer()
    private var severity = Severity.ok, beat = -1

    override init() {
        super.init()
        for l in [faint, bright] {
            l.fillColor = nil
            l.lineJoin = .round
            l.lineCap = .round
            stage.addSublayer(l)
        }
        head.opacity = 0
        stage.addSublayer(head)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ s: Severity, beat b: Int) {
        guard s != severity || b != beat else { return }
        (severity, beat) = (s, b)
        refresh(glide: false, restart: true)
    }

    /// Two beats across the width. A worse state beats higher and less evenly.
    private var trace: CGPath {
        let p = CGMutablePath(), w = bounds.width, mid = bounds.midY
        let tall = bounds.height / 2 - 2
        let high: CGFloat = severity >= .bad ? 1 : severity == .warn ? 0.85 : 0.6
        p.move(to: CGPoint(x: 1, y: mid))
        for (start, size) in [(0.12, high), (0.58, severity >= .warn ? high * 0.6 : high)] as [(CGFloat, CGFloat)] {
            for (dx, dy) in [(0, 0), (0.05, 0.22), (0.09, 0), (0.13, -0.25), (0.18, 1), (0.23, -0.7), (0.27, 0)] as [(CGFloat, CGFloat)] {
                p.addLine(to: CGPoint(x: (start + dx) * w, y: mid + dy * size * tall))
            }
        }
        p.addLine(to: CGPoint(x: w - 1, y: mid))
        return p
    }

    override func place() {
        let color = severity <= .info ? NSColor(Theme.teal) : NSColor(severity.color)
        for (l, alpha, width) in [(faint, 0.2, 1.5), (bright, 0.95, 1.8)] as [(CAShapeLayer, CGFloat, CGFloat)] {
            l.frame = bounds
            l.path = trace
            l.lineWidth = width
            l.strokeColor = color.withAlphaComponent(alpha).cgColor
        }
        head.bounds = CGRect(x: 0, y: 0, width: 5.pt, height: 5.pt)
        head.cornerRadius = 2.5.pt
        head.backgroundColor = color.cgColor
    }

    /// Once across, a little slower than anything else here because it is a drawing and not a wait.
    override func move() {
        let seconds = 0.9
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        (draw.fromValue, draw.toValue, draw.duration) = (0, 1, seconds)
        bright.add(draw, forKey: "draw")
        let run = CAKeyframeAnimation(keyPath: "position"), fade = CAKeyframeAnimation(keyPath: "opacity")
        run.path = trace
        run.calculationMode = .paced
        (fade.values, fade.keyTimes) = ([1, 1, 0], [0, 0.85, 1])
        let both = CAAnimationGroup()
        (both.animations, both.duration) = ([run, fade], seconds)
        head.add(both, forKey: "run")
    }
}
