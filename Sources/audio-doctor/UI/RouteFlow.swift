import AppKit
import ClaudeMacKit
import SwiftUI

/// The lines between the boxes of the route, with sound moving along them.
///
/// Sound going into an app is teal, sound coming out is indigo, and a route in
/// call mode is slow and amber, or red when the headset is stuck there. Core Animation moves the drops, so the app does
/// nothing between one change of route and the next, and nothing at all while
/// its window is covered or closed.
struct RouteFlow: NSViewRepresentable {
    let edges: [GraphEdge]
    /// The lines to pick out, or nil when the pointer is on no box.
    let lit: Set<String>?
    let compact: Bool

    func makeNSView(context: Context) -> RouteFlowView { RouteFlowView() }
    func updateNSView(_ v: RouteFlowView, context: Context) { v.show(edges, lit: lit, compact: compact) }
}

final class RouteFlowView: SettingsKit.BannerView {
    private final class Line {
        let edge: GraphEdge
        let holder = CALayer(), stroke = CAShapeLayer()
        var drops: [CALayer] = []
        init(_ e: GraphEdge) { edge = e }
    }

    private var lines: [Line] = []
    private var lit: Set<String>?
    private var compact = false

    func show(_ edges: [GraphEdge], lit new: Set<String>?, compact c: Bool) {
        let before = lines.map(\.edge)
        if edges != before || c != compact {
            compact = c
            lit = new
            rebuild(edges)
            refresh(glide: false, restart: true)
            // A route that was not there a moment ago draws itself in. The first picture just appears.
            if !before.isEmpty, !Motion.still {
                let old = Set(before.map(\.id))
                for l in lines where !old.contains(l.edge.id) { drawIn(l) }
            }
        } else if new != lit {
            lit = new
            CATransaction.begin()
            CATransaction.setAnimationDuration(Motion.still ? 0 : 0.13)
            emphasise()
            CATransaction.commit()
        }
    }

    private func rebuild(_ edges: [GraphEdge]) {
        lines.forEach { $0.holder.removeFromSuperlayer() }
        lines = edges.map { e in
            let l = Line(e)
            l.stroke.fillColor = nil
            l.stroke.lineCap = .round
            l.holder.addSublayer(l.stroke)
            if e.kind != .standby {
                l.drops = (0..<max(2, Int(e.length / (compact ? 12.pt : 17.pt)))).map { _ in
                    let halo = CALayer(), core = CALayer()
                    halo.addSublayer(core)
                    l.holder.addSublayer(halo)
                    return halo
                }
            }
            stage.addSublayer(l.holder)
            return l
        }
    }

    /// The boxes are placed from the top left; layers here count from the bottom.
    private func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: bounds.height - p.y) }

    private func path(_ e: GraphEdge) -> CGPath {
        let p = CGMutablePath()
        p.move(to: flip(e.from))
        p.addCurve(to: flip(e.to), control1: flip(e.c1), control2: flip(e.c2))
        return p
    }

    private func tint(_ e: GraphEdge) -> NSColor {
        e.kind == .stuck ? .systemRed : e.kind == .call ? .systemOrange : e.from.x < bounds.midX - 1 ? NSColor(Theme.teal) : NSColor(Theme.indigo)
    }

    override func place() {
        for l in lines {
            let color = tint(l.edge)
            l.holder.frame = bounds
            l.stroke.frame = bounds
            l.stroke.path = path(l.edge)
            l.stroke.strokeColor = color.withAlphaComponent(l.edge.kind == .standby ? 0.6 : 0.4).cgColor
            l.stroke.lineDashPattern = l.edge.kind == .standby ? [3, 4] : nil
            let r: CGFloat = compact ? 1.9.pt : 2.6.pt
            for (i, halo) in l.drops.enumerated() {
                halo.bounds = CGRect(x: 0, y: 0, width: r * 4, height: r * 4)
                halo.cornerRadius = r * 2
                halo.backgroundColor = color.withAlphaComponent(0.25).cgColor
                halo.position = flip(l.edge.point(at: (Double(i) + 0.5) / Double(l.drops.count)))
                if let core = halo.sublayers?.first {
                    core.frame = CGRect(x: r, y: r, width: r * 2, height: r * 2)
                    core.cornerRadius = r
                    core.backgroundColor = color.cgColor
                }
            }
        }
        emphasise()
    }

    private func emphasise() {
        let base: CGFloat = compact ? 1.6 : 2
        for l in lines {
            let on = lit?.contains(l.edge.id)
            l.holder.opacity = on == false ? 0.15 : 1
            l.stroke.lineWidth = on == true ? base + 1.2 : base
        }
    }

    override func move() {
        for l in lines {
            if l.edge.kind == .standby {
                let drift = CABasicAnimation(keyPath: "lineDashPhase")
                (drift.fromValue, drift.toValue, drift.duration) = (0, -7, 1.4)
                loop(drift, on: l.stroke)
                continue
            }
            let seconds = Double(max(l.edge.length, 14)) / (l.edge.kind == .active ? 30 : 14)
            for (i, drop) in l.drops.enumerated() {
                let along = CAKeyframeAnimation(keyPath: "position"), fade = CAKeyframeAnimation(keyPath: "opacity")
                along.path = path(l.edge)
                along.calculationMode = .paced
                (fade.values, fade.keyTimes) = ([0, 1, 1, 0], [0, 0.2, 0.8, 1])
                let both = CAAnimationGroup()
                (both.animations, both.duration) = ([along, fade], seconds)
                both.timeOffset = seconds * (Double(i) + 0.5) / Double(l.drops.count)
                loop(both, on: drop)
            }
        }
    }

    /// Thirty pictures a second is plenty for something this small.
    private func loop(_ a: CAAnimation, on layer: CALayer) {
        (a.repeatCount, a.isRemovedOnCompletion) = (.infinity, false)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        layer.add(a, forKey: "flow")
    }

    private func drawIn(_ l: Line) {
        let grow = CABasicAnimation(keyPath: "strokeEnd")
        (grow.fromValue, grow.toValue, grow.duration) = (0, 1, 0.45)
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        l.stroke.add(grow, forKey: "drawIn")
    }
}
