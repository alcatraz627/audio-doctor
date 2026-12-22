import SwiftUI

/// The last few minutes of audio as horizontal lanes: which output and mic
/// were in use (coloured per device, striped while in call mode) and when each
/// app was playing or recording, over a rail with a dot for each event.
///
/// The pointer picks one moment: a line falls through the lanes, what was on
/// just then stays lit, and the foot says it in words. A moment can also be
/// pointed at from outside, which is how the list of events lights its place here.
struct ActivityTimeline: View {
    let history: [HistorySample]
    var events: [LogEntry] = []
    var minutes: Double = 10
    var maxAppLanes = 5
    /// A moment picked elsewhere on the screen.
    var mark: Date?
    /// Told the moment under the pointer, or nil when it leaves.
    var onScrub: (Date?) -> Void = { _ in }

    @State private var pointer: CGFloat?

    init(history: [HistorySample], events: [LogEntry] = [], minutes: Double = 10, mark: Date? = nil,
         pointer: CGFloat? = nil, onScrub: @escaping (Date?) -> Void = { _ in }) {
        self.history = history
        self.events = events
        self.minutes = minutes
        self.mark = mark
        self.onScrub = onScrub
        _pointer = State(initialValue: pointer)
    }

    private var laneH: CGFloat { 18.pt }
    private var gap: CGFloat { 6.pt }
    private var labelW: CGFloat { 96.pt }
    private var railH: CGFloat { 12.pt }

    var body: some View {
        // Ten minutes across this width move about a point a second, so once every two is smooth.
        TimelineView(.periodic(from: .now, by: 2)) { tl in
            let scale = TimeScale(end: tl.date, minutes: minutes)
            let lanes = TimelineLane.build(history, scale: scale, most: maxAppLanes)
            let lanesH = CGFloat(lanes.count) * (laneH + gap)
            VStack(alignment: .leading, spacing: 5.pt) {
                HStack(alignment: .top, spacing: 8.pt) {
                    VStack(alignment: .trailing, spacing: gap) {
                        ForEach(lanes) { label($0) }
                    }
                    GeometryReader { geo in
                        let w = geo.size.width
                        let at = pointer.map { min(max($0, 0), w) } ?? mark.flatMap { scale.x($0, w) }
                        ZStack(alignment: .topLeading) {
                            LaneCanvas(lanes: lanes, history: history, events: events, scale: scale,
                                       laneH: laneH, gap: gap, railY: lanesH + railH / 2 - gap / 2)
                                .opacity(at == nil ? 1 : 0.45)
                            if let at {
                                MomentCanvas(lanes: lanes, x: at, moment: scale.date(at, w), scale: scale, laneH: laneH, gap: gap)
                            }
                        }
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p):
                                pointer = p.x
                                onScrub(scale.date(p.x, w))
                            case .ended:
                                pointer = nil
                                onScrub(nil)
                            }
                        }
                        .animation(Motion.fast, value: at == nil)
                    }
                    .frame(height: lanesH + railH - gap / 2)
                }
                foot(scale)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The last \(Int(minutes)) minutes of audio")
        .accessibilityValue(RouteStory.lastMinutes(history, minutes: minutes))
    }

    private func label(_ l: TimelineLane) -> some View {
        HStack(spacing: 5.pt) {
            Text(l.label).font(.system(size: 10.5.pt)).foregroundStyle(.secondary).lineLimit(1)
            if let icon = l.app.flatMap(AppIcon.image(named:)) {
                Image(nsImage: icon).resizable().frame(width: 14.pt, height: 14.pt)
            } else if let symbol = l.symbol {
                Image(systemName: symbol).font(.system(size: 9.5.pt)).foregroundStyle(.tertiary).frame(width: 14.pt)
            }
        }
        .frame(width: labelW, height: laneH, alignment: .trailing)
        .hint(l.label)
    }

    /// One row of fixed height: the clock along the lanes, or the moment under the pointer.
    private func foot(_ scale: TimeScale) -> some View {
        GeometryReader { geo in
            let left = labelW + 8.pt, w = geo.size.width - left
            if let when = pointer.map({ scale.date(min(max($0, 0), w), w) }) ?? mark {
                Text(describe(at: when, now: scale.end)).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let first = history.first?.at
                ForEach(Array(stride(from: 0.0, through: minutes, by: 2)), id: \.self) { ago in
                    let x = w * CGFloat(1 - ago / minutes)
                    let known = first.map { $0 <= scale.end.addingTimeInterval(-ago * 60) } ?? false
                    Text(ago == 0 ? "now" : "\(Int(ago)) min")
                        .foregroundStyle(known || ago == 0 ? .secondary : .quaternary)
                        .fixedSize()
                        .frame(width: 0, alignment: ago == 0 ? .trailing : ago == minutes ? .leading : .center)
                        .offset(x: left + x)
                }
            }
        }
        .font(.system(size: 10.5.pt).monospacedDigit())
        .frame(height: 14.pt)
    }

    private func describe(at t: Date, now: Date) -> String {
        let ago = Int(now.timeIntervalSince(t))
        let when = ago < 5 ? "now" : Self.clockSeconds.string(from: t)
        guard let s = history.last(where: { $0.at <= t }) else { return "\(when)   Audio Doctor wasn't running" }
        if s.gap { return "\(when)   the Mac was asleep" }
        let callMode = (s.output?.isInCallMode ?? false) ? ", call mode" : ""
        var parts = ["\(s.output?.name ?? "no output")\(callMode)", "mic \(s.input?.name ?? "none")"]
        if !s.playing.isEmpty { parts.append("\(s.playing.joined(separator: ", ")) playing") }
        if !s.recording.isEmpty { parts.append("\(s.recording.joined(separator: ", ")) recording") }
        return "\(when)   " + parts.joined(separator: " · ")
    }

    static let clockSeconds: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let palette: [Color] = [.teal, .indigo, .purple, .pink, .mint, .blue, .cyan, .brown]
    private static var given: [String: Int] = [:]

    /// A colour per device name, kept while the app runs. The name picks it, and two
    /// devices whose names pick the same one get different ones while any are left.
    static func color(for name: String) -> Color {
        if let i = given[name] { return palette[i] }
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let first = Int(h % UInt32(palette.count)), taken = Set(given.values)
        let i = (0..<palette.count).map { (first + $0) % palette.count }.first { !taken.contains($0) } ?? first
        given[name] = i
        return palette[i]
    }
}

/// Where a moment falls across a width that ends now.
struct TimeScale: Equatable {
    let end: Date
    let minutes: Double
    var start: Date { end.addingTimeInterval(-minutes * 60) }

    func x(_ d: Date, clamped w: CGFloat) -> CGFloat { min(w, max(0, CGFloat(d.timeIntervalSince(start) / (minutes * 60)) * w)) }
    /// Nil for a moment that has left the picture.
    func x(_ d: Date, _ w: CGFloat) -> CGFloat? { d < start || d > end.addingTimeInterval(3) ? nil : x(d, clamped: w) }
    func date(_ x: CGFloat, _ w: CGFloat) -> Date { start.addingTimeInterval(Double(min(max(x, 0), w) / max(w, 1)) * minutes * 60) }
}

/// One row of the timeline and the stretches of time it was on.
struct TimelineLane: Identifiable, Equatable {
    struct Bar: Equatable {
        let start: Date, end: Date
        let name: String
        let color: Color
        let striped: Bool

        /// The name, or as much of it as fits in whole words, so the colours need no key.
        func name(in r: CGRect, of ctx: GraphicsContext) {
            let words = name.split(separator: " ")
            var tries = (1...max(1, words.count)).reversed().map { words.prefix($0).joined(separator: " ") }
            if striped { tries.insert("\(name), call mode", at: 0) }
            for t in tries {
                let text = ctx.resolve(Text(t).font(.system(size: 9.5.pt, weight: .semibold)).foregroundColor(.white))
                if text.measure(in: CGSize(width: CGFloat.infinity, height: r.height)).width + 12.pt < r.width {
                    ctx.draw(text, at: CGPoint(x: r.minX + 7.pt, y: r.midY), anchor: .leading)
                    return
                }
            }
        }
    }

    let id: String, label: String
    var symbol: String?
    var app: String?
    var bars: [Bar] = []

    @MainActor static func build(_ history: [HistorySample], scale: TimeScale, most: Int) -> [TimelineLane] {
        func spans(_ value: (HistorySample) -> (name: String, color: Color, striped: Bool)?) -> [Bar] {
            var bars: [Bar] = []
            for (i, s) in history.enumerated() {
                let end = i + 1 < history.count ? history[i + 1].at : scale.end
                guard end > scale.start, let v = value(s) else { continue }
                let b = Bar(start: max(s.at, scale.start), end: end, name: v.name, color: v.color, striped: v.striped)
                if let last = bars.last, last.end == b.start, last.name == b.name, last.color == b.color, last.striped == b.striped {
                    bars[bars.count - 1] = Bar(start: last.start, end: b.end, name: b.name, color: b.color, striped: b.striped)
                } else {
                    bars.append(b)
                }
            }
            return bars
        }
        var lanes = [
            TimelineLane(id: "out", label: "Output", symbol: "speaker.wave.2.fill", bars: spans { s in
                s.gap ? nil : s.output.map { ($0.name, $0.isInCallMode ? .red : ActivityTimeline.color(for: $0.name), $0.isInCallMode) }
            }),
            // A headset mic that's recording is what causes call mode, so it stripes too.
            TimelineLane(id: "in", label: "Mic", symbol: "mic.fill", bars: spans { s in
                s.gap ? nil : s.input.map {
                    let call = $0.transport.isBluetooth && !s.recording.isEmpty
                    return ($0.name, call ? .red : ActivityTimeline.color(for: $0.name), call)
                }
            }),
        ]
        let apps = Array(Set(history.filter { $0.at > scale.start || $0 == history.last }.flatMap { $0.playing + $0.recording })).sorted()
        for app in apps.prefix(most) {
            lanes.append(TimelineLane(id: "app-\(app)", label: app, symbol: "app.badge", app: app, bars: spans { s in
                if s.recording.contains(app) { return (s.playing.contains(app) ? "in a call" : "recording", .orange, false) }
                if s.playing.contains(app) { return ("playing", .accentColor, false) }
                return nil
            }))
        }
        if apps.count > most { lanes.append(TimelineLane(id: "more", label: "+\(apps.count - most) more")) }
        return lanes
    }
}

/// The lanes themselves. Drawn when time or the history moves on, never for the pointer.
private struct LaneCanvas: View {
    let lanes: [TimelineLane], history: [HistorySample], events: [LogEntry]
    let scale: TimeScale
    let laneH: CGFloat, gap: CGFloat, railY: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, lanesH = CGFloat(lanes.count) * (laneH + gap) - gap
            // Every two minutes, a faint line to read the clock by.
            for ago in stride(from: 2.0, to: scale.minutes, by: 2) {
                let x = w * CGFloat(1 - ago / scale.minutes)
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1.pt, height: railY)), with: .color(.primary.opacity(0.07)))
            }
            // Before the first sample there is no data at all; say so rather than drawing "nothing happened".
            let known = scale.x(history.first?.at ?? scale.end, clamped: w)
            for (i, lane) in lanes.enumerated() {
                let y = CGFloat(i) * (laneH + gap)
                let track = Path(roundedRect: CGRect(x: 0, y: y, width: w, height: laneH), cornerRadius: 5.pt)
                ctx.fill(track, with: .color(.secondary.opacity(0.09)))
                if known > 2 {
                    ctx.drawLayer { layer in
                        layer.clip(to: Path(roundedRect: CGRect(x: 0, y: y, width: known, height: laneH), cornerRadius: 5.pt))
                        layer.stroke(hatch(CGRect(x: 0, y: y, width: known, height: laneH), every: 6), with: .color(.secondary.opacity(0.16)), lineWidth: 1)
                    }
                }
                for b in lane.bars { draw(b, y: y, w: w, in: ctx) }
            }
            // Sleep shows as hatching across every lane, not as a solid "steady" bar.
            for (i, s) in history.enumerated() where s.gap {
                let end = i + 1 < history.count ? history[i + 1].at : scale.end
                guard end > scale.start else { continue }
                let x0 = scale.x(s.at, clamped: w), r = CGRect(x: x0, y: 0, width: max(2, scale.x(end, clamped: w) - x0), height: lanesH)
                ctx.fill(Path(r), with: .color(.secondary.opacity(0.12)))
                ctx.drawLayer { layer in
                    layer.clip(to: Path(r))
                    layer.stroke(hatch(r, every: 6), with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                }
            }
            // The rail: a dot for each thing that happened.
            ctx.fill(Path(CGRect(x: 0, y: railY - 0.5, width: w, height: 1.pt)), with: .color(.primary.opacity(0.08)))
            for e in events {
                guard let x = scale.x(e.at, w) else { continue }
                let r: CGFloat = e.kind.important ? 3.pt : 2.pt
                ctx.fill(Path(ellipseIn: CGRect(x: min(w - r, max(r, x)) - r, y: railY - r, width: r * 2, height: r * 2)), with: .color(e.kind.color))
            }
        }
    }

    private func draw(_ b: TimelineLane.Bar, y: CGFloat, w: CGFloat, in ctx: GraphicsContext) {
        let x0 = scale.x(b.start, clamped: w)
        let r = CGRect(x: x0, y: y, width: max(3, scale.x(b.end, clamped: w) - x0), height: laneH)
        let shape = Path(roundedRect: r, cornerRadius: min(5.pt, r.width / 2))
        ctx.fill(shape, with: .linearGradient(Gradient(colors: [b.color.opacity(0.62), b.color.opacity(0.88)]),
                                              startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.minY)))
        if b.striped {
            ctx.drawLayer { layer in
                layer.clip(to: shape)
                layer.stroke(hatch(r, every: 7), with: .color(.white.opacity(0.3)), lineWidth: 1.5)
            }
        }
        b.name(in: r, of: ctx)
    }

    private func hatch(_ r: CGRect, every step: CGFloat) -> Path {
        var p = Path()
        var x = r.minX - r.height
        while x < r.maxX {
            p.move(to: CGPoint(x: x, y: r.maxY))
            p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += step
        }
        return p
    }
}

/// The picked moment: a line through the lanes, and what was on at it, drawn at full strength.
private struct MomentCanvas: View {
    let lanes: [TimelineLane]
    let x: CGFloat
    let moment: Date
    let scale: TimeScale
    let laneH: CGFloat, gap: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let line = min(size.width - 1, max(1, x))
            for (i, lane) in lanes.enumerated() {
                let y = CGFloat(i) * (laneH + gap)
                guard let b = lane.bars.last(where: { $0.start <= moment && moment <= $0.end.addingTimeInterval(2) }) else { continue }
                let x0 = scale.x(b.start, clamped: size.width)
                let r = CGRect(x: x0, y: y, width: max(3, scale.x(b.end, clamped: size.width) - x0), height: laneH)
                let shape = Path(roundedRect: r, cornerRadius: min(5.pt, r.width / 2))
                ctx.fill(shape, with: .color(b.color.opacity(0.75)))
                ctx.stroke(shape, with: .color(b.color), lineWidth: 1.5)
                b.name(in: r, of: ctx)
            }
            ctx.fill(Path(CGRect(x: line - 0.75, y: 0, width: 1.5.pt, height: size.height)), with: .color(.primary.opacity(0.75)))
            ctx.fill(Path(ellipseIn: CGRect(x: line - 3.pt, y: size.height - 6.pt, width: 6.pt, height: 6.pt)), with: .color(.primary))
        }
        .allowsHitTesting(false)
    }
}

extension LogEntry.Kind {
    var color: Color {
        switch self {
        case .healed: return .green
        case .warning: return .orange
        case .quality: return .red
        case .route: return .accentColor
        case .app: return .purple
        case .device: return .teal
        case .info: return .secondary
        }
    }
}

extension HistorySample: Equatable {
    static func == (a: HistorySample, b: HistorySample) -> Bool { a.at == b.at && a.sameRoute(as: b) }
}
