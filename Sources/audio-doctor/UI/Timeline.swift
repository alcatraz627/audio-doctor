import SwiftUI

/// The last few minutes of audio as horizontal lanes: which output and mic
/// were in use (coloured per device, striped in amber during a call and in red when stuck) and when each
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
    /// Wide enough for the longest name on it, up to a third of a narrow window.
    static func labelWidth(_ labels: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 10.5.pt)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(max(widest.rounded(.up) + 21.pt, 64.pt), 180.pt)
    }
    private var railH: CGFloat { 12.pt }

    var body: some View {
        // Ten minutes across this width move about a point a second, so once every two is smooth.
        TimelineView(.periodic(from: .now, by: 2)) { tl in
            let scale = TimeScale(end: tl.date, minutes: minutes)
            let lanes = TimelineLane.build(history, scale: scale, most: maxAppLanes)
            let lanesH = CGFloat(lanes.count) * (laneH + gap), labelW = Self.labelWidth(lanes.map(\.label))
            VStack(alignment: .leading, spacing: 5.pt) {
                HStack(alignment: .top, spacing: 8.pt) {
                    VStack(alignment: .trailing, spacing: gap) {
                        ForEach(lanes) { label($0, width: labelW) }
                    }
                    GeometryReader { geo in
                        let w = geo.size.width
                        let at = pointer.map { min(max($0, 0), w) } ?? mark.flatMap { scale.x($0, w) }
                        ZStack(alignment: .topLeading) {
                            LanePicture(lanes: lanes, history: history, events: events, scale: scale, w: w,
                                        laneH: laneH, gap: gap, railY: lanesH + railH / 2 - gap / 2)
                                .opacity(at == nil ? 1 : 0.45)
                            if let at {
                                MomentPicture(lanes: lanes, w: w, x: at, moment: scale.date(at, w), scale: scale, laneH: laneH, gap: gap)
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
                foot(scale, left: labelW + 8.pt)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The last \(Int(minutes)) minutes of audio")
        .accessibilityValue(RouteStory.lastMinutes(history, minutes: minutes))
    }

    private func label(_ l: TimelineLane, width: CGFloat) -> some View {
        HStack(spacing: 5.pt) {
            Text(l.label).font(.system(size: 10.5.pt)).foregroundStyle(.secondary).lineLimit(1)
            if let icon = l.app.flatMap(AppIcon.image(named:)) {
                Image(nsImage: icon).resizable().frame(width: 14.pt, height: 14.pt)
            } else if let symbol = l.symbol {
                Image(systemName: symbol).font(.system(size: 9.5.pt)).foregroundStyle(Theme.quiet).frame(width: 14.pt)
            }
        }
        .frame(width: width, height: laneH, alignment: .trailing)
        .hint(l.label)
    }

    /// One row of fixed height: the clock along the lanes, or the moment under the pointer.
    private func foot(_ scale: TimeScale, left: CGFloat) -> some View {
        GeometryReader { geo in
            let w = geo.size.width - left
            let at = pointer.map { scale.date(min(max($0, 0), w), w) }
            if let when = at ?? mark {
                Text(Self.describe(at: when, in: history, scale: scale, isEvent: at == nil)).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let first = history.first?.at
                ForEach(Array(stride(from: 0.0, through: minutes, by: 2)), id: \.self) { ago in
                    let x = w * CGFloat(1 - ago / minutes)
                    let known = first.map { $0 <= scale.end.addingTimeInterval(-ago * 60) } ?? false
                    Text(ago == 0 ? "now" : "\(Int(ago)) min")
                        .foregroundStyle(known || ago == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                        .fixedSize()
                        .frame(width: 0, alignment: ago == 0 ? .trailing : ago == minutes ? .leading : .center)
                        .offset(x: left + x)
                }
            }
        }
        .font(.system(size: 10.5.pt).monospacedDigit())
        .frame(height: 14.pt)
    }

    /// One moment in words. An event is something the app saw, so it was running then,
    /// even when the event is older than the history or came before its first reading.
    static func describe(at t: Date, in history: [HistorySample], scale: TimeScale, isEvent: Bool = false) -> String {
        let ago = Int(scale.end.timeIntervalSince(t))
        let when = ago < 5 ? "now" : Self.clockSeconds.string(from: t)
        if isEvent, t < scale.start { return "\(when)   before this timeline" }
        guard let s = history.last(where: { $0.at <= t }) else {
            return "\(when)   \(isEvent ? "before the first reading" : "Audio Doctor wasn't running")"
        }
        if s.gap { return "\(when)   the Mac was asleep" }
        let callMode = (s.output?.isInCallMode ?? false) ? ", call mode" : ""
        var parts = ["\(s.output?.name ?? "no output")\(callMode)", "mic \(s.mics.isEmpty ? "none" : s.mics.map(\.name).joined(separator: ", "))"]
        if !s.playing.isEmpty { parts.append("\(s.playing.joined(separator: ", ")) playing") }
        if !s.recording.isEmpty { parts.append("\(s.recording.joined(separator: ", ")) recording") }
        if !s.appsKnown { parts.append("app activity unavailable") }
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
    /// A stretch of time as a place and a width, never too thin to see.
    func span(_ a: Date, _ b: Date, _ w: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let x0 = x(a, clamped: w)
        return (x0, max(3, x(b, clamped: w) - x0))
    }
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
                let state: AudioSnapshot.CallState = s.stuck ? .stuck : .call
                return s.gap ? nil : s.output.map { ($0.name, $0.isInCallMode ? state.color : ActivityTimeline.color(for: $0.name), $0.isInCallMode) }
            }),
            // A headset mic that's being recorded from is what causes call mode, so it stripes too.
            TimelineLane(id: "in", label: "Mic", symbol: "mic.fill", bars: spans { s in
                guard !s.gap, let first = s.mics.first else { return nil }
                let call = s.recordedFrom.contains { $0.transport.isBluetooth }, name = s.mics.map(\.name).joined(separator: ", ")
                return (name, call ? AudioSnapshot.CallState.call.color : ActivityTimeline.color(for: first.name), call)
            }),
        ]
        let apps = Array(Set(history.filter { $0.at > scale.start || $0 == history.last }.flatMap { $0.playing + $0.recording })).sorted()
        for app in apps.prefix(most) {
            lanes.append(TimelineLane(id: "app-\(app)", label: app, symbol: "app.badge", app: app, bars: spans { s in
                if s.recording.contains(app) { return (s.playing.contains(app) ? "recording and playing" : "recording", .orange, false) }
                if s.playing.contains(app) { return ("playing", .accentColor, false) }
                return nil
            }))
        }
        if apps.count > most { lanes.append(TimelineLane(id: "more", label: "+\(apps.count - most) more")) }
        return lanes
    }
}

/// Slanted lines across a shape's box: asleep, not running, or call mode.
private struct Hatch: Shape {
    let every: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        var x = r.minX - r.height
        while x < r.maxX {
            p.move(to: CGPoint(x: x, y: r.maxY))
            p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += every
        }
        return p
    }
}

/// Dots along a line, as one shape however many there are.
private struct Dots: Shape {
    let xs: [CGFloat], radius: CGFloat

    func path(in r: CGRect) -> Path {
        var p = Path()
        for x in xs {
            p.addEllipse(in: CGRect(x: min(r.maxX - radius, max(radius, x)) - radius, y: r.midY - radius, width: radius * 2, height: radius * 2))
        }
        return p
    }
}

/// One stretch of time. The name goes inside, as much of it as fits in whole words, so the colours need no key.
private struct BarView: View {
    let bar: TimelineLane.Bar
    let size: CGSize
    var lit = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(5.pt, size.width / 2), style: .continuous)
        shape.fill(LinearGradient(colors: [bar.color.opacity(lit ? 0.9 : 0.62), bar.color.opacity(lit ? 0.9 : 0.88)], startPoint: .leading, endPoint: .trailing))
            .overlay { if bar.striped && !lit { Hatch(every: 7.pt).stroke(.white.opacity(0.3), lineWidth: 1.5).clipShape(shape) } }
            .overlay { if lit { shape.strokeBorder(bar.color, lineWidth: 1.5) } }
            .overlay(alignment: .leading) {
                if size.width > 24.pt {
                    ViewThatFits(in: .horizontal) {
                        ForEach(names, id: \.self) { Text($0).fixedSize() }
                        Color.clear.frame(width: 0)
                    }
                    .font(.system(size: 9.5.pt, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 6.pt)
                }
            }
            .frame(width: size.width, height: size.height)
    }

    private var names: [String] {
        let words = bar.name.split(separator: " ")
        let short = (1...max(1, words.count)).reversed().map { words.prefix($0).joined(separator: " ") }.filter { !$0.hasSuffix(" and") }
        return (bar.striped ? ["\(bar.name), call mode"] : []) + short
    }
}

/// The lanes themselves. Drawn when time or the history moves on, never for the pointer.
///
/// Plain shapes and not a Canvas: the first Canvas on any screen brings in the
/// graphics renderer, 80 MB that stays for as long as the app runs.
private struct LanePicture: View {
    let lanes: [TimelineLane], history: [HistorySample], events: [LogEntry]
    let scale: TimeScale
    let w: CGFloat, laneH: CGFloat, gap: CGFloat, railY: CGFloat

    var body: some View {
        // Before the first sample there is no data at all; say so rather than drawing "nothing happened".
        let known = scale.x(history.first?.at ?? scale.end, clamped: w)
        ZStack(alignment: .topLeading) {
            ForEach(Array(lanes.enumerated()), id: \.element.id) { i, lane in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 5.pt).fill(Color.secondary.opacity(0.09))
                    if known > 2 {
                        Hatch(every: 6.pt).stroke(Color.secondary.opacity(0.16), lineWidth: 1).frame(width: known)
                            .clipShape(RoundedRectangle(cornerRadius: 5.pt))
                    }
                }
                .frame(width: w, height: laneH, alignment: .topLeading)
                .offset(y: CGFloat(i) * (laneH + gap))
            }
            // Every two minutes, a faint line to read the clock by.
            ForEach(Array(stride(from: 2.0, to: scale.minutes, by: 2)), id: \.self) { ago in
                Color.primary.opacity(0.07).frame(width: 1.pt, height: railY).offset(x: w * CGFloat(1 - ago / scale.minutes))
            }
            ForEach(Array(lanes.enumerated()), id: \.element.id) { i, lane in
                ForEach(lane.bars, id: \.start) { b in
                    let r = scale.span(b.start, b.end, w)
                    BarView(bar: b, size: CGSize(width: r.width, height: laneH)).offset(x: r.x, y: CGFloat(i) * (laneH + gap))
                }
            }
            // Sleep shows as hatching across every lane, not as a solid "steady" bar.
            ForEach(sleeps, id: \.start) { s in
                let r = scale.span(s.start, s.end, w)
                Hatch(every: 6.pt).stroke(Color.secondary.opacity(0.3), lineWidth: 1).background(Color.secondary.opacity(0.12)).clipped()
                    .frame(width: r.width, height: CGFloat(lanes.count) * (laneH + gap) - gap)
                    .offset(x: r.x)
            }
            // The rail: a dot for each thing that happened.
            Color.primary.opacity(0.08).frame(width: w, height: 1.pt).offset(y: railY - 0.5)
            ForEach(LogEntry.Kind.allCases, id: \.self) { k in
                let xs = events.filter { $0.kind == k }.compactMap { scale.x($0.at, w) }
                if !xs.isEmpty {
                    Dots(xs: xs, radius: k.important ? 3.pt : 2.pt).fill(k.color).frame(width: w, height: 6.pt).offset(y: railY - 3.pt)
                }
            }
        }
        .frame(width: w, alignment: .topLeading)
    }

    private var sleeps: [(start: Date, end: Date)] {
        history.indices.filter { history[$0].gap }.compactMap { i in
            let end = i + 1 < history.count ? history[i + 1].at : scale.end
            return end > scale.start ? (max(history[i].at, scale.start), end) : nil
        }
    }
}

/// The picked moment: a line through the lanes, and what was on at it, drawn at full strength.
private struct MomentPicture: View {
    let lanes: [TimelineLane]
    let w: CGFloat, x: CGFloat
    let moment: Date
    let scale: TimeScale
    let laneH: CGFloat, gap: CGFloat

    var body: some View {
        let line = min(w - 1, max(1, x))
        ZStack(alignment: .topLeading) {
            ForEach(Array(lanes.enumerated()), id: \.element.id) { i, lane in
                if let b = lane.bars.last(where: { $0.start <= moment && moment <= $0.end.addingTimeInterval(2) }) {
                    let r = scale.span(b.start, b.end, w)
                    BarView(bar: b, size: CGSize(width: r.width, height: laneH), lit: true).offset(x: r.x, y: CGFloat(i) * (laneH + gap))
                }
            }
            VStack(spacing: 0) {
                Color.primary.opacity(0.75).frame(width: 1.5.pt)
                Circle().fill(Color.primary).frame(width: 6.pt, height: 6.pt)
            }
            .frame(width: 6.pt)
            .offset(x: line - 3.pt)
        }
        .allowsHitTesting(false)
    }
}

extension LogEntry.Kind {
    var color: Color {
        switch self {
        case .healed: return .green
        case .warning: return .orange
        case .quality: return Theme.yellow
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
