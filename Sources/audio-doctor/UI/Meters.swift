import AppKit
import ClaudeMacKit
import Combine
import SwiftUI

/// The parts of the Levels card that move with the sound. Each is a handful of
/// layers told a new size twenty times a second; Core Animation glides between
/// the readings, so they move at the screen's own rate and the app only sends
/// numbers.
class MeterView: SettingsKit.BannerView {
    private var heard: AnyCancellable?

    func follow(_ levels: LevelMonitor) {
        guard heard == nil else { return }
        take(levels.reading)
        heard = levels.ticks.sink { [weak self] r in self?.take(r) }
    }

    /// Show a reading. Called for every one while the panel is open.
    func take(_ r: LevelMonitor.Reading) {}

    func glide(over seconds: Double, _ change: () -> Void) {
        CATransaction.begin()
        if Motion.still || bounds.isEmpty { CATransaction.setDisableActions(true) } else {
            CATransaction.setAnimationDuration(seconds)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        }
        change()
        CATransaction.commit()
    }

    /// Dynamic colours have to be read under the view's own appearance.
    func colored(_ change: @escaping () -> Void) { effectiveAppearance.performAsCurrentDrawingAppearance(change) }
}

// MARK: Segment meter

/// A row of lit segments: teal, then orange, then red near full scale, with a
/// tick at the held peak. Dimmed when there is nothing to measure.
struct SegmentMeter: NSViewRepresentable {
    enum Source { case left, right, mic }
    /// Follow a live reading, or show `level` and `peak` as they are given.
    var live: (LevelMonitor, Source)?
    var level: Float = 0, peak: Float = 0

    func makeNSView(context: Context) -> SegmentMeterView {
        let v = SegmentMeterView()
        if let (levels, source) = live {
            v.source = source
            v.follow(levels)
        }
        return v
    }

    func updateNSView(_ v: SegmentMeterView, context: Context) { if live == nil { v.set(level, peak: peak) } }
}

final class SegmentMeterView: MeterView {
    static let segments = 26
    var source: SegmentMeter.Source?
    private let unlit = (0..<segments).map { _ in CALayer() }
    private let lit = CALayer(), tick = CALayer()
    private let colors = (0..<segments).map { _ in CALayer() }
    private var level: Float = 0, peak: Float = 0

    override init() {
        super.init()
        unlit.forEach(stage.addSublayer)
        lit.masksToBounds = true
        lit.anchorPoint = .zero
        colors.forEach(lit.addSublayer)
        stage.addSublayer(lit)
        stage.addSublayer(tick)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func take(_ r: LevelMonitor.Reading) {
        switch source {
        case .left: set(r.left, peak: r.peakLeft)
        case .right: set(r.right, peak: r.peakRight)
        case .mic: set(r.mic, peak: r.micPeak)
        case nil: break
        }
    }

    func set(_ l: Float, peak p: Float) {
        guard l != level || p != peak else { return }
        let falling = l < level
        (level, peak) = (l, p)
        glide(over: falling ? 0.14 : 0.06) { size() }
    }

    private func size() {
        let w = bounds.width / CGFloat(Self.segments)
        lit.bounds = CGRect(x: 0, y: 0, width: (CGFloat(level) * CGFloat(Self.segments)).rounded(.up) * w, height: bounds.height)
        tick.position = CGPoint(x: min(bounds.width - 1.pt, bounds.width * CGFloat(peak)), y: bounds.midY)
        tick.opacity = peak > 0.01 ? 1 : 0
    }

    override func place() {
        let w = bounds.width / CGFloat(Self.segments)
        for (i, pair) in zip(unlit, colors).enumerated() {
            let frac = Double(i) / Double(Self.segments)
            for s in [pair.0, pair.1] {
                s.frame = CGRect(x: CGFloat(i) * w, y: 0, width: w - 2, height: bounds.height)
                s.cornerRadius = 1.5.pt
            }
            pair.0.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            pair.1.backgroundColor = (frac > 0.85 ? .systemRed : frac > 0.7 ? .systemOrange : NSColor(Theme.teal)).cgColor
        }
        lit.position = .zero
        tick.bounds = CGRect(x: 0, y: 0, width: 2.pt, height: bounds.height)
        tick.cornerRadius = 1.pt
        tick.backgroundColor = NSColor.labelColor.cgColor
        size()
    }
}

// MARK: Spectrum

/// Bars from 50 Hz to 20 kHz, each with a cap that stays up a moment and then
/// falls. From `cut` up the bars take a warning colour over a wash of it: the range the output's
/// format can't carry. The bar under the pointer stays lit while the rest dim.
struct Spectrum: NSViewRepresentable {
    let levels: LevelMonitor
    let cut: Int?
    /// In call mode with nothing recording: the lost range is red, and not amber.
    let stuck: Bool
    let pointed: Int?

    func makeNSView(context: Context) -> SpectrumView {
        let v = SpectrumView()
        v.follow(levels)
        return v
    }

    func updateNSView(_ v: SpectrumView, context: Context) { v.mark(cut: cut, stuck: stuck, pointed: pointed) }
}

final class SpectrumView: MeterView {
    private let bars = (0..<Levels.bandCount).map { _ in CALayer() }
    private let fills = (0..<Levels.bandCount).map { _ in CAGradientLayer() }
    private let caps = (0..<Levels.bandCount).map { _ in CALayer() }
    private let lost = CALayer(), edge = CAShapeLayer()
    private var values = [Float](repeating: 0, count: Levels.bandCount)
    private var held = [Float](repeating: 0, count: Levels.bandCount)
    private var cut: Int?, stuck = false, pointed: Int?

    override init() {
        super.init()
        stage.addSublayer(lost)
        for (bar, fill) in zip(bars, fills) {
            bar.masksToBounds = true
            bar.anchorPoint = .zero
            (fill.startPoint, fill.endPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
            bar.addSublayer(fill)
            stage.addSublayer(bar)
        }
        caps.forEach(stage.addSublayer)
        edge.lineDashPattern = [3, 2]
        edge.lineWidth = 1
        stage.addSublayer(edge)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func mark(cut c: Int?, stuck s: Bool, pointed p: Int?) {
        if c != cut || s != stuck { (cut, stuck) = (c, s); refresh(glide: false) }
        if p != pointed { pointed = p; glide(over: 0.13) { emphasise() } }
    }

    override func take(_ r: LevelMonitor.Reading) {
        guard r.bands != values, r.bands.count == values.count else { return }
        // All of it falling to nothing is the end of the sound: let it down slowly.
        let ended = r.bands.allSatisfy { $0 == 0 }
        for i in values.indices { held[i] = ended ? 0 : max(r.bands[i], held[i] - 0.014) }
        let old = values
        values = r.bands
        glide(over: ended ? 0.6 : 0.07) {
            for i in values.indices where abs(values[i] - old[i]) > 0.002 || ended { bars[i].bounds.size.height = height(values[i]) }
            for i in caps.indices {
                caps[i].position.y = capY(i)
                caps[i].opacity = capStrength(i)
            }
        }
    }

    private func height(_ v: Float) -> CGFloat { max(2.pt, bounds.height * CGFloat(v)) }
    private func capY(_ i: Int) -> CGFloat { min(bounds.height - 1.pt, bounds.height * CGFloat(held[i]) + 2.pt) }

    override func place() {
        let w = bounds.width / CGFloat(bars.count), tint = stuck ? NSColor.systemRed : .systemOrange
        for i in bars.indices {
            let dropped = cut.map { i >= $0 } ?? false
            bars[i].position = CGPoint(x: CGFloat(i) * w + 1, y: 0)
            bars[i].bounds = CGRect(x: 0, y: 0, width: w - 2, height: height(values[i]))
            bars[i].cornerRadius = 1.4.pt
            fills[i].frame = CGRect(x: 0, y: 0, width: w - 2, height: bounds.height)
            fills[i].colors = dropped ? [tint.withAlphaComponent(0.55).cgColor, tint.withAlphaComponent(0.55).cgColor]
                : [NSColor(Theme.teal).cgColor, NSColor(Theme.indigo).cgColor]
            caps[i].bounds = CGRect(x: 0, y: 0, width: w - 2, height: 1.2.pt)
            caps[i].backgroundColor = (dropped ? tint : .labelColor).withAlphaComponent(0.45).cgColor
        }
        for i in caps.indices { caps[i].position = CGPoint(x: CGFloat(i) * w + w / 2, y: capY(i)) }
        let x = CGFloat(cut ?? 0) * w
        lost.isHidden = cut == nil
        edge.isHidden = cut == nil
        lost.frame = CGRect(x: x, y: 0, width: bounds.width - x, height: bounds.height)
        lost.cornerRadius = 4.pt
        lost.backgroundColor = tint.withAlphaComponent(0.14).cgColor
        let line = CGMutablePath()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: bounds.height))
        edge.path = line
        edge.strokeColor = tint.cgColor
        emphasise()
    }

    private func emphasise() {
        for i in bars.indices {
            bars[i].opacity = strength(i)
            caps[i].opacity = capStrength(i)
        }
    }

    private func strength(_ i: Int) -> Float { pointed.map { $0 == i ? 1 : 0.35 } ?? 1 }
    /// A cap with nothing to hold up is not there.
    private func capStrength(_ i: Int) -> Float { held[i] > 0.02 ? strength(i) : 0 }
}

// MARK: Mic strip

/// The last 30 seconds of the mic as a strip, newest at the right.
/// What rises above the noise floor is teal; the rest is grey.
struct MicStrip: NSViewRepresentable {
    let levels: LevelMonitor
    let floor: Float?
    let pointed: Int?

    func makeNSView(context: Context) -> MicStripView {
        let v = MicStripView()
        v.follow(levels)
        return v
    }

    func updateNSView(_ v: MicStripView, context: Context) { v.mark(floor: floor, pointed: pointed) }
}

final class MicStripView: MeterView {
    private let quiet = CAShapeLayer(), voice = CAShapeLayer(), spot = CAShapeLayer(), line = CAShapeLayer()
    private var points: [Float] = []
    private var floor: Float?, pointed: Int?

    override init() {
        super.init()
        [quiet, voice, spot, line].forEach(stage.addSublayer)
        line.lineDashPattern = [2, 3]
        line.lineWidth = 1
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func mark(floor r: Float?, pointed p: Int?) {
        guard r != floor || p != pointed else { return }
        (floor, pointed) = (r, p)
        redraw()
    }

    override func take(_ r: LevelMonitor.Reading) {
        guard r.micHistory != points else { return }
        points = r.micHistory
        redraw()
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        colored { self.place() }
        CATransaction.commit()
    }

    override func place() {
        guard bounds.width > 0 else { return }
        let step = bounds.width / CGFloat(LevelMonitor.moments), first = LevelMonitor.moments - points.count
        let a = CGMutablePath(), b = CGMutablePath(), c = CGMutablePath()
        for (i, db) in points.enumerated() {
            let slot = first + i, v = Levels.unit(db: db)
            let h = max(1.5.pt, bounds.height * CGFloat(v)), w = max(1, step - 1.2)
            let bar = CGRect(x: CGFloat(slot) * step, y: 0, width: w, height: h)
            let into = pointed == slot ? c : v > (floor ?? 0) + 0.06 ? b : a
            into.addRoundedRect(in: bar, cornerWidth: min(w, h) / 2, cornerHeight: min(w, h) / 2)
        }
        (quiet.path, voice.path, spot.path) = (a, b, c)
        quiet.fillColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        voice.fillColor = NSColor(Theme.teal).withAlphaComponent(pointed == nil ? 0.9 : 0.4).cgColor
        spot.fillColor = NSColor(Theme.teal).cgColor
        let across = CGMutablePath()
        let y = bounds.height * CGFloat(floor ?? 0)
        across.move(to: CGPoint(x: 0, y: y))
        across.addLine(to: CGPoint(x: bounds.width, y: y))
        line.path = across
        line.isHidden = floor == nil
        line.strokeColor = NSColor.secondaryLabelColor.cgColor
    }
}
