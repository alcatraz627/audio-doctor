import SwiftUI

/// The live audio routing graph: mics on the left, what's using sound in the
/// middle, speakers and headphones on the right.
///
/// Devices in use carry the brand ring; others are dimmed but present, with
/// their rank on your list. Particles stream along routes that carry sound
/// right now; the plain default route (mic → Mac → speaker) breathes slowly
/// when nothing is playing. Call mode turns a route red.
struct RouteGraph: View {
    let snapshot: AudioSnapshot
    let settings: DoctorSettings
    var compact = false

    var body: some View {
        let layout = GraphLayout(snapshot, settings: settings, compact: compact)
        GeometryReader { geo in
            let g = layout.placed(in: geo.size)
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
                    Canvas { ctx, _ in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        for e in g.edges { draw(e, t: t, in: &ctx) }
                    }
                }
                ForEach(g.nodes) { n in
                    GraphNodeView(node: n, compact: compact)
                        .frame(width: n.rect.width, height: n.rect.height)
                        .position(x: n.rect.midX, y: n.rect.midY)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: g.signature)
        }
        .frame(height: layout.height)
    }

    private func draw(_ e: GraphEdge, t: Double, in ctx: inout GraphicsContext) {
        var path = Path()
        path.move(to: e.from)
        path.addCurve(to: e.to, control1: e.c1, control2: e.c2)
        let width: CGFloat = compact ? 1.6 : 2.2
        switch e.kind {
        case .standby:
            // The default route with nothing playing: a slow breath, no particles.
            let breath = 0.45 + 0.3 * (sin(t * 1.6) + 1) / 2
            ctx.stroke(path, with: .linearGradient(Gradient(colors: [Theme.teal.opacity(breath), Theme.indigo.opacity(breath)]),
                                                   startPoint: e.from, endPoint: e.to),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, dash: [3, 4], dashPhase: CGFloat(-t * 6)))
        case .active, .call:
            let hot = e.kind == .call
            let shading: GraphicsContext.Shading = hot
                ? .color(.red.opacity(0.55))
                : .linearGradient(Gradient(colors: [Theme.teal.opacity(0.7), Theme.indigo.opacity(0.7)]), startPoint: e.from, endPoint: e.to)
            ctx.stroke(path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round))
            // Particles: evenly spaced, each fading in and out along the way.
            let count = compact ? 3 : 5
            let speed = hot ? 0.28 : 0.55
            for k in 0..<count {
                let p = (t * speed + Double(k) / Double(count)).truncatingRemainder(dividingBy: 1)
                let pt = e.point(at: p)
                let r: CGFloat = (compact ? 2 : 2.8) * CGFloat(0.7 + 0.3 * sin(p * .pi))
                let color: Color = hot ? .red : (p < 0.5 ? Theme.teal : Theme.indigo)
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r * 2, y: pt.y - r * 2, width: r * 4, height: r * 4)),
                         with: .color(color.opacity(0.18 * sin(p * .pi))))
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                         with: .color(color.opacity(0.4 + 0.6 * sin(p * .pi))))
            }
        }
    }
}

struct GraphNode: Identifiable {
    enum Kind { case mic, speaker, app, hub, more }
    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let symbol: String
    let inUse: Bool
    let callMode: Bool
    let active: Bool
    let rank: Int?
    /// The full text for the hint: the whole name and what the box means, since the box truncates.
    var help = ""
    var rect: CGRect = .zero
}

struct GraphEdge: Identifiable {
    enum Kind { case active, call, standby }
    let id: String
    let kind: Kind
    var from: CGPoint = .zero, to: CGPoint = .zero, c1: CGPoint = .zero, c2: CGPoint = .zero

    func point(at t: Double) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * from.x + b * c1.x + c * c2.x + d * to.x, y: a * from.y + b * c1.y + c * c2.y + d * to.y)
    }
}

/// Decides what appears in the graph, then places it for a given size.
struct GraphLayout {
    private(set) var mics: [GraphNode] = []
    private(set) var middle: [GraphNode] = []
    private(set) var speakers: [GraphNode] = []
    private var links: [(from: String, to: String, kind: GraphEdge.Kind)] = []
    let compact: Bool

    var nodeH: CGFloat { compact ? 34.pt : 44.pt }
    var gap: CGFloat { compact ? 6.pt : 8.pt }
    var rows: Int { max(mics.count, middle.count, speakers.count, 1) }
    var height: CGFloat { CGFloat(rows) * nodeH + CGFloat(rows - 1) * gap + 4 }

    init(_ s: AudioSnapshot, settings: DoctorSettings, compact: Bool) {
        self.compact = compact
        let used = Set(s.clients.flatMap { $0.outputDeviceIDs + $0.inputDeviceIDs })
        func show(_ d: DeviceInfo) -> Bool {
            let current = d.id == s.current(d.direction)?.id
            if compact { return current || used.contains(d.objectID) }
            return current || used.contains(d.objectID) || !settings.isHidden(d)
        }
        func order(_ list: [DeviceInfo]) -> [DeviceInfo] {
            list.sorted { a, b in
                let ra = settings.rank(of: a) ?? 99, rb = settings.rank(of: b) ?? 99
                return ra == rb ? a.name < b.name : ra < rb
            }
        }

        for d in order(s.devices(.input).filter(show)) {
            let recording = s.clients.contains { $0.isRecording && $0.inputDeviceIDs.contains(d.objectID) }
            mics.append(node(d, kind: .mic, inUse: d.id == s.current(.input)?.id,
                             callMode: recording && d.transport.isBluetooth, active: recording, settings: settings))
        }
        for d in order(s.devices(.output).filter(show)) {
            let playing = s.clients.contains { $0.isPlaying && $0.outputDeviceIDs.contains(d.objectID) }
            speakers.append(node(d, kind: .speaker, inUse: d.id == s.current(.output)?.id,
                                 callMode: d.isInCallMode, active: playing, settings: settings))
        }

        let maxApps = compact ? 3 : 6
        let apps = s.clients
        let shown = apps.count > maxApps ? Array(apps.prefix(maxApps - 1)) : apps
        if shown.isEmpty {
            // Nothing using audio: show the Mac itself routing mic to speaker.
            let known = s.clientsAvailable
            // Before the first read nothing is known, so the Mac is not yet "idle".
            let read = s.takenAt != .distantPast
            middle.append(GraphNode(id: "hub", kind: .hub, title: !read ? "Checking" : known ? "Mac" : "Apps unknown",
                                    subtitle: !read ? "" : known ? (compact ? "idle" : "nothing in use") : "macOS isn't reporting apps",
                                    symbol: "laptopcomputer", inUse: false, callMode: false, active: false, rank: nil,
                                    help: !read ? "Waiting for the first read of your devices"
                                        : known ? "This Mac, with nothing playing or recording" : "macOS isn't reporting which apps use audio"))
            if let m = s.current(.input) { links.append(("mic-\(m.id)", "hub", .standby)) }
            if let o = s.current(.output) { links.append(("hub", "spk-\(o.id)", .standby)) }
        }
        for c in shown {
            let role = [c.isRecording ? "recording" : nil, c.isPlaying ? "playing" : nil].compactMap { $0 }.joined(separator: " · ")
            middle.append(GraphNode(id: "app-\(c.pid)", kind: .app, title: c.name, subtitle: compact ? "" : role,
                                    symbol: c.isSystem ? "bell" : c.isSelf ? "stethoscope" : "app.badge",
                                    inUse: false, callMode: false, active: true, rank: nil,
                                    help: role.isEmpty ? c.name : "\(c.name), \(role.replacingOccurrences(of: " · ", with: " and "))"))
            if c.isRecording {
                for id in c.inputDeviceIDs.isEmpty ? [s.defaultInputID] : c.inputDeviceIDs {
                    guard let d = s.device(objectID: id, .input) else { continue }
                    links.append(("mic-\(d.id)", "app-\(c.pid)", d.transport.isBluetooth ? .call : .active))
                }
            }
            if c.isPlaying {
                for id in c.outputDeviceIDs.isEmpty ? [s.defaultOutputID] : c.outputDeviceIDs {
                    guard let d = s.device(objectID: id, .output) else { continue }
                    links.append(("app-\(c.pid)", "spk-\(d.id)", d.isInCallMode ? .call : .active))
                }
            }
        }
        if apps.count > shown.count {
            middle.append(GraphNode(id: "more", kind: .more, title: "+\(apps.count - shown.count) more", subtitle: "",
                                    symbol: "ellipsis", inUse: false, callMode: false, active: false, rank: nil,
                                    help: "\(apps.count - shown.count) more apps use audio"))
        }
    }

    private func node(_ d: DeviceInfo, kind: GraphNode.Kind, inUse: Bool, callMode: Bool, active: Bool,
                      settings: DoctorSettings) -> GraphNode {
        let ch = d.isInCallMode || d.channels == 1 ? "mono" : d.channels == 2 ? "stereo" : "\(d.channels) ch"
        let khz = d.sampleRate >= 1000 ? String(format: "%g kHz", (d.sampleRate / 100).rounded() / 10) : "?"
        let title = compact ? ch : d.name
        let sub = compact ? khz : (d.isVirtual ? "virtual · \(d.formatLabel)" : "\(d.transport.label) · \(d.formatLabel)")
        // The compact box shows only the channels and rate, so its hint is where the device is named.
        let rank = settings.rank(of: d).map { $0 + 1 }
        let help = compact ? "\(d.name), \(ch), \(khz)"
            : rank.map { "\(d.name), number \($0) on your list" } ?? d.name
        return GraphNode(id: (kind == .mic ? "mic-" : "spk-") + d.id, kind: kind, title: title, subtitle: sub, symbol: d.symbol,
                         inUse: inUse, callMode: callMode, active: active, rank: rank, help: help)
    }

    /// Positions for every node and edge at this size.
    func placed(in size: CGSize) -> (nodes: [GraphNode], edges: [GraphEdge], signature: String) {
        let usable = size.width
        let sideW = compact ? min(96.pt, usable * 0.3) : min(250.pt, usable * 0.36)
        let midW = compact ? min(104.pt, usable * 0.32) : min(190.pt, usable * 0.24)
        let xs = [sideW / 2, size.width / 2, size.width - sideW / 2]
        let widths = [sideW, midW, sideW]

        func stack(_ list: [GraphNode], col: Int) -> [GraphNode] {
            let total = CGFloat(list.count) * nodeH + CGFloat(max(0, list.count - 1)) * gap
            let top = (size.height - total) / 2
            return list.enumerated().map { i, n in
                var n = n
                n.rect = CGRect(x: xs[col] - widths[col] / 2, y: top + CGFloat(i) * (nodeH + gap), width: widths[col], height: nodeH)
                return n
            }
        }
        let all = stack(mics, col: 0) + stack(middle, col: 1) + stack(speakers, col: 2)
        let byID = Dictionary(all.map { ($0.id, $0.rect) }, uniquingKeysWith: { a, _ in a })
        let edges: [GraphEdge] = links.compactMap { l in
            guard let a = byID[l.from], let b = byID[l.to] else { return nil }
            var e = GraphEdge(id: "\(l.from)>\(l.to)", kind: l.kind)
            e.from = CGPoint(x: a.maxX, y: a.midY)
            e.to = CGPoint(x: b.minX, y: b.midY)
            let dx = (e.to.x - e.from.x) * 0.55
            e.c1 = CGPoint(x: e.from.x + dx, y: e.from.y)
            e.c2 = CGPoint(x: e.to.x - dx, y: e.to.y)
            return e
        }
        return (all, edges, all.map(\.id).joined(separator: ","))
    }
}

/// One box in the graph.
struct GraphNodeView: View {
    let node: GraphNode
    let compact: Bool
    @State private var pulse = false

    var body: some View {
        let dim = (node.kind == .mic || node.kind == .speaker) && !node.inUse && !node.active
        HStack(spacing: compact ? 6.pt : 9.pt) {
            ZStack {
                Circle().fill(iconFill)
                Image(systemName: node.symbol)
                    .font(.system(size: compact ? 10.pt : 12.pt, weight: .semibold))
                    .foregroundStyle(node.inUse || node.active ? Color.white : Color.secondary)
            }
            .frame(width: compact ? 20.pt : 26.pt, height: compact ? 20.pt : 26.pt)
            .scaleEffect(node.active && pulse ? 1.08 : 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4.pt) {
                    Text(node.title)
                        .font(.system(size: compact ? 10.5.pt : 12.pt, weight: node.inUse ? .semibold : .medium, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if let rank = node.rank, !compact {
                        Text("#\(rank)").font(.system(size: 9.pt, weight: .bold, design: .rounded)).foregroundStyle(.tertiary)
                            .hint("Number \(rank) on your list")
                    }
                }
                if !node.subtitle.isEmpty {
                    Text(node.callMode && !compact ? "CALL MODE · \(node.subtitle)" : node.subtitle)
                        .font(.system(size: compact ? 9.pt : 10.pt).monospacedDigit())
                        .foregroundStyle(node.callMode ? Color.red : Color.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 6.pt : 9.pt)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: compact ? 9.pt : 11.pt, style: .continuous).fill(Theme.card))
        .overlay(ring)
        .shadow(color: glow.opacity(node.inUse || node.active ? (pulse ? 0.35 : 0.18) : 0), radius: pulse ? 8 : 4)
        .opacity(dim ? 0.55 : 1)
        .onAppear {
            guard node.active || node.inUse else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
        .hint(node.help)
    }

    private var glow: Color { node.callMode ? .red : Theme.teal }

    private var iconFill: AnyShapeStyle {
        if node.callMode { return AnyShapeStyle(Color.red) }
        if node.inUse || node.active { return AnyShapeStyle(Theme.brand) }
        return AnyShapeStyle(Theme.well)
    }

    @ViewBuilder private var ring: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 9.pt : 11.pt, style: .continuous)
        if node.callMode {
            shape.strokeBorder(Color.red.opacity(0.8), lineWidth: 1.5)
        } else if node.inUse {
            shape.strokeBorder(Theme.brand, lineWidth: 1.5)
        } else if node.kind == .hub || node.kind == .more {
            shape.strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        } else {
            shape.strokeBorder(Theme.stroke, lineWidth: 1)
        }
    }
}
