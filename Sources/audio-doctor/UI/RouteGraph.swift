import SwiftUI

/// The live audio routing graph: mics on the left, what's using sound in the
/// middle, speakers and headphones on the right.
///
/// Devices in use carry the brand ring; others are dimmed but present, with
/// their rank on your list. Sound moves along the routes that carry it right
/// now; with nothing playing, the default route is a drifting dashed line.
/// Call mode turns a route red. The pointer on a box picks out everything that
/// box is joined to and quiets the rest.
struct RouteGraph: View {
    let snapshot: AudioSnapshot
    let settings: DoctorSettings
    var compact = false
    /// The box the pointer is on, for a screen that lights it from elsewhere too.
    var pointed: Binding<String?>?
    @State private var own: String?

    var body: some View {
        let layout = GraphLayout(snapshot, settings: settings, compact: compact)
        let at = pointed?.wrappedValue ?? own
        GeometryReader { geo in
            let g = layout.placed(in: geo.size)
            let route = at.flatMap { layout.route(through: $0) }
            ZStack(alignment: .topLeading) {
                RouteFlow(edges: g.edges, lit: route?.edges, compact: compact)
                ForEach(g.nodes) { n in
                    GraphNodeView(node: n, compact: compact, pointed: at == n.id,
                                  quiet: route.map { !$0.nodes.contains(n.id) } ?? false)
                        .frame(width: n.rect.width, height: n.rect.height)
                        .onHover { inside in point(inside ? n.id : nil, leaving: n.id) }
                        .position(x: n.rect.midX, y: n.rect.midY)
                        .transition(.opacity)
                }
            }
            .animation(Motion.move, value: g.signature)
            .animation(Motion.fast, value: at)
        }
        .frame(height: layout.height)
    }

    /// Leaving one box can be told after entering the next, so only the box being left clears.
    private func point(_ id: String?, leaving: String) {
        let now = pointed?.wrappedValue ?? own
        if id == nil, now != leaving { return }
        if let pointed { pointed.wrappedValue = id } else { own = id }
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
    /// The app's own icon, in place of the symbol.
    var icon: NSImage?
    var rect: CGRect = .zero
}

struct GraphEdge: Identifiable, Equatable {
    enum Kind { case active, call, standby }
    let id: String
    let kind: Kind
    var from: CGPoint = .zero, to: CGPoint = .zero, c1: CGPoint = .zero, c2: CGPoint = .zero

    /// Near enough for spacing drops along it: the straight line between the ends.
    var length: CGFloat { hypot(to.x - from.x, to.y - from.y) }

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
    /// Apps on a device that the picture has no box for, by the device's box.
    private var undrawn: [String: [String]] = [:]
    let compact: Bool

    var nodeH: CGFloat { compact ? 34.pt : 44.pt }
    var gap: CGFloat { compact ? 6.pt : 8.pt }
    var rows: Int { max(mics.count, middle.count, speakers.count, 1) }
    var height: CGFloat { CGFloat(rows) * nodeH + CGFloat(rows - 1) * gap + 4 }

    @MainActor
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

        // The devices an app records from and plays to. One that names none is on the default.
        func recordedFrom(_ c: ClientInfo) -> [DeviceInfo] {
            c.isRecording ? (c.inputDeviceIDs.isEmpty ? [s.defaultInputID] : c.inputDeviceIDs).compactMap { s.device(objectID: $0, .input) } : []
        }
        func playedOn(_ c: ClientInfo) -> [DeviceInfo] {
            c.isPlaying ? (c.outputDeviceIDs.isEmpty ? [s.defaultOutputID] : c.outputDeviceIDs).compactMap { s.device(objectID: $0, .output) } : []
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
                                    subtitle: !read ? "" : known ? "idle" : "macOS isn't reporting apps",
                                    symbol: "laptopcomputer", inUse: false, callMode: false, active: false, rank: nil,
                                    help: !read ? "Waiting for the first read of your devices"
                                        : known ? "This Mac, with nothing playing or recording" : "macOS isn't reporting which apps use audio"))
            if let m = s.current(.input) { links.append(("mic-\(m.id)", "hub", .standby)) }
            if let o = s.current(.output) { links.append(("hub", "spk-\(o.id)", .standby)) }
        }
        for c in shown {
            let role = [c.isRecording ? "recording" : nil, c.isPlaying ? "playing" : nil].compactMap { $0 }.joined(separator: " and ")
            let short = c.isRecording && c.isPlaying ? "both ways" : role
            middle.append(GraphNode(id: "app-\(c.pid)", kind: .app, title: c.name, subtitle: compact ? "" : short,
                                    symbol: c.isSystem ? "bell" : c.isSelf ? "stethoscope" : "app.badge",
                                    inUse: false, callMode: false, active: true, rank: nil,
                                    help: role.isEmpty ? c.name : "\(c.name), \(role)", icon: AppIcon.image(for: c)))
            for d in recordedFrom(c) { links.append(("mic-\(d.id)", "app-\(c.pid)", d.transport.isBluetooth ? .call : .active)) }
            for d in playedOn(c) { links.append(("app-\(c.pid)", "spk-\(d.id)", d.isInCallMode ? .call : .active)) }
        }
        for c in apps.dropFirst(shown.count) {
            for d in recordedFrom(c) { undrawn["mic-\(d.id)", default: []].append(c.name) }
            for d in playedOn(c) { undrawn["spk-\(d.id)", default: []].append(c.name) }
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
        let sub = compact ? khz : (callMode ? d.formatLabel : d.isVirtual ? "virtual · \(d.formatLabel)" : "\(d.transport.label) · \(d.formatLabel)")
        // The compact box shows only the channels and rate, so its hint is where the device is named.
        let rank = settings.rank(of: d).map { $0 + 1 }
        let help = compact ? "\(d.name), \(ch), \(khz)"
            : rank.map { "\(d.name), number \($0) on your list" } ?? d.name
        return GraphNode(id: (kind == .mic ? "mic-" : "spk-") + d.id, kind: kind, title: title, subtitle: sub, symbol: d.symbol,
                         inUse: inUse, callMode: callMode, active: active, rank: rank, help: help)
    }

    /// Everything joined to one box: an app's devices, or a device's apps and what else they use.
    func route(through id: String) -> (nodes: Set<String>, edges: Set<String>)? {
        guard (mics + middle + speakers).contains(where: { $0.id == id }) else { return nil }
        let apps = Set(middle.map(\.id))
        var nodes: Set<String> = [id]
        for l in links where l.from == id || l.to == id { nodes.formUnion([l.from, l.to]) }
        if !apps.contains(id) {
            for l in links where nodes.contains(l.from) && apps.contains(l.from) || nodes.contains(l.to) && apps.contains(l.to) {
                nodes.formUnion([l.from, l.to])
            }
        }
        let joined = links.filter { nodes.contains($0.from) && nodes.contains($0.to) }.map { "\($0.from)>\($0.to)" }
        return (nodes, Set(joined))
    }

    /// One line about a box and what it is joined to, for the pointer resting on it.
    func words(for id: String) -> String? {
        let all = mics + middle + speakers
        guard let n = all.first(where: { $0.id == id }) else { return nil }
        func names(_ ids: [String], and more: [String] = []) -> String {
            (ids.compactMap { i in all.first { $0.id == i }?.title } + more).joined(separator: ", ")
        }
        let unseen = undrawn[id] ?? []
        let ins = names(links.filter { $0.to == id }.map(\.from), and: n.kind == .speaker ? unseen : [])
        let outs = names(links.filter { $0.from == id }.map(\.to), and: n.kind == .mic ? unseen : [])
        switch n.kind {
        case .app, .hub:
            return [ins, n.title, outs].filter { !$0.isEmpty }.joined(separator: "  →  ")
        case .mic:
            return outs.isEmpty || outs == "Mac" ? "\(n.title), not recording" : "\(n.title)  →  \(outs)"
        case .speaker:
            return ins.isEmpty || ins == "Mac" ? "\(n.title), silent" : "\(ins)  →  \(n.title)"
        case .more: return n.help
        }
    }

    /// Positions for every node and edge at this size.
    func placed(in size: CGSize) -> (nodes: [GraphNode], edges: [GraphEdge], signature: String) {
        let usable = size.width
        // The lines need room too: sound moving along them is the point of the picture.
        let sideW = compact ? min(88.pt, usable * 0.275) : min(250.pt, usable * 0.325)
        let midW = compact ? min(110.pt, usable * 0.34) : min(190.pt, usable * 0.235)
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
    var pointed = false
    /// The pointer is on a box this one is not joined to.
    var quiet = false

    var body: some View {
        let dim = (node.kind == .mic || node.kind == .speaker) && !node.inUse && !node.active
        let disc: CGFloat = compact ? 20.pt : 26.pt
        HStack(spacing: compact ? 6.pt : 8.pt) {
            Group {
                if let icon = node.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    ZStack {
                        Circle().fill(iconFill)
                        Image(systemName: node.symbol)
                            .font(.system(size: compact ? 10.pt : 12.pt, weight: .semibold))
                            .foregroundStyle(node.inUse || node.active ? Color.white : Color.secondary)
                    }
                }
            }
            .frame(width: disc, height: disc)
            .overlay(alignment: .bottomTrailing) { if let rank = node.rank, !compact { badge(rank) } }
            VStack(alignment: .leading, spacing: 0) {
                Text(node.title)
                    .font(.system(size: compact ? 10.5.pt : 12.pt, weight: node.inUse ? .semibold : .medium, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !node.subtitle.isEmpty {
                    Text(node.callMode && !compact ? "call mode · \(node.subtitle)" : node.subtitle)
                        .font(.system(size: compact ? 9.pt : 10.pt).monospacedDigit())
                        .foregroundStyle(node.callMode ? Color.red : Color.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, compact ? 6.pt : 8.pt)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: compact ? 9.pt : 11.pt, style: .continuous).fill(Theme.card))
        .overlay(ring)
        .shadow(color: glow.opacity(pointed ? 0.45 : node.inUse || node.active ? 0.22 : 0), radius: pointed ? 9 : 5)
        .scaleEffect(pointed && !Motion.still ? 1.04 : 1)
        .opacity(quiet ? 0.3 : dim && !pointed ? 0.6 : 1)
        .contentShape(Rectangle())
        .hint(node.help)
    }

    /// The place on your list, on the corner of the picture so the name keeps the room.
    private func badge(_ rank: Int) -> some View {
        Text("\(rank)")
            .font(.system(size: 8.pt, weight: .bold, design: .rounded))
            .foregroundStyle(node.inUse ? Color.white : Color.secondary)
            .frame(minWidth: 13.pt, minHeight: 13.pt)
            .background(Circle().fill(node.inUse ? AnyShapeStyle(Theme.indigo) : AnyShapeStyle(Theme.surface)))
            .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
            .offset(x: 4.pt, y: 3.pt)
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
        } else if pointed {
            shape.strokeBorder(Theme.teal.opacity(0.7), lineWidth: 1)
        } else if node.kind == .hub || node.kind == .more {
            shape.strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        } else {
            shape.strokeBorder(Theme.stroke, lineWidth: 1)
        }
    }
}
