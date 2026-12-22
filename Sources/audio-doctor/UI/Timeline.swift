import SwiftUI

/// The last few minutes of audio as horizontal lanes: which output and mic
/// were in use (coloured per device, red while in call mode) and when each
/// app was playing or recording. Hover to read the exact moment.
struct ActivityTimeline: View {
    let history: [HistorySample]
    var minutes: Double = 10
    var compact = false
    var maxAppLanes = 5

    @State private var hoverX: CGFloat?
    @State private var trackW: CGFloat = 1

    private struct Lane: Identifiable {
        let id: String
        let label: String
        let bars: [Bar]
    }

    private struct Bar {
        let start: Date, end: Date
        let color: Color
        let striped: Bool
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            let now = tl.date
            let start = now.addingTimeInterval(-minutes * 60)
            let lanes = buildLanes(start: start, now: now)
            let laneH: CGFloat = compact ? 9 : 16
            let gap: CGFloat = compact ? 5 : 7
            let labelW: CGFloat = compact ? 44 : 92

            VStack(alignment: .leading, spacing: 4.pt) {
                HStack(alignment: .top, spacing: 6.pt) {
                    VStack(alignment: .trailing, spacing: gap) {
                        ForEach(lanes) { l in
                            Text(l.label).font(.system(size: compact ? 8.5.pt : 10.5.pt)).foregroundStyle(.secondary)
                                .lineLimit(1).frame(width: labelW, height: laneH, alignment: .trailing)
                                .hint(l.label)
                        }
                    }
                    GeometryReader { geo in
                        let w = geo.size.width
                        Canvas { ctx, size in
                            let span = now.timeIntervalSince(start)
                            func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / span) * w }
                            // Before the first sample there is no data at all; say so rather than drawing "nothing happened".
                            let dataStart = history.first?.at ?? now
                            let unknownW = dataStart > start ? x(dataStart) : 0
                            for (i, lane) in lanes.enumerated() {
                                let y = CGFloat(i) * (laneH + gap)
                                ctx.fill(Path(roundedRect: CGRect(x: 0, y: y, width: w, height: laneH), cornerRadius: laneH / 2),
                                         with: .color(.secondary.opacity(0.08)))
                                if unknownW > 2 {
                                    let r = CGRect(x: 0, y: y, width: unknownW, height: laneH)
                                    var hatch = Path()
                                    var hx = -laneH
                                    while hx < unknownW {
                                        hatch.move(to: CGPoint(x: hx, y: y + laneH))
                                        hatch.addLine(to: CGPoint(x: hx + laneH, y: y))
                                        hx += 5
                                    }
                                    ctx.drawLayer { layer in
                                        layer.clip(to: Path(roundedRect: r, cornerRadius: laneH / 2))
                                        layer.stroke(hatch, with: .color(.secondary.opacity(0.18)), lineWidth: 1)
                                    }
                                }
                                for b in lane.bars {
                                    let r = CGRect(x: x(b.start), y: y, width: max(2, x(b.end) - x(b.start)), height: laneH)
                                    let shape = Path(roundedRect: r, cornerRadius: laneH / 2)
                                    ctx.fill(shape, with: .color(b.color.opacity(0.75)))
                                    if b.striped {
                                        var stripes = Path()
                                        var sx = r.minX - laneH
                                        while sx < r.maxX {
                                            stripes.move(to: CGPoint(x: sx, y: r.maxY))
                                            stripes.addLine(to: CGPoint(x: sx + laneH, y: r.minY))
                                            sx += 6
                                        }
                                        ctx.drawLayer { layer in
                                            layer.clip(to: shape)
                                            layer.stroke(stripes, with: .color(.white.opacity(0.35)), lineWidth: 1.5)
                                        }
                                    }
                                }
                            }
                            // Sleep shows as hatching across every lane, not as a solid "steady" bar.
                            for (i, s) in history.enumerated() where s.gap {
                                let end = i + 1 < history.count ? history[i + 1].at : now
                                guard end > start else { continue }
                                let gx0 = x(max(s.at, start)), gx1 = x(end)
                                let r = CGRect(x: gx0, y: 0, width: max(2, gx1 - gx0), height: size.height)
                                ctx.fill(Path(r), with: .color(.secondary.opacity(0.12)))
                                var zz = Path()
                                var hx = gx0 - size.height
                                while hx < gx1 {
                                    zz.move(to: CGPoint(x: hx, y: size.height))
                                    zz.addLine(to: CGPoint(x: hx + size.height, y: 0))
                                    hx += 6
                                }
                                ctx.drawLayer { layer in
                                    layer.clip(to: Path(r))
                                    layer.stroke(zz, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                                }
                            }
                            if let hx = hoverX {
                                var line = Path()
                                line.move(to: CGPoint(x: hx, y: 0))
                                line.addLine(to: CGPoint(x: hx, y: size.height))
                                ctx.stroke(line, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                            }
                        }
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let p): hoverX = p.x
                            case .ended: hoverX = nil
                            }
                        }
                        .hint("Striped bars are call mode")
                        .onAppear { trackW = w }
                        .onChange(of: w) { _, new in trackW = new }
                    }
                    .frame(height: CGFloat(lanes.count) * (laneH + gap) - gap)
                }
                // One fixed-height row: the time axis, or the moment under the pointer.
                // Same height either way, so hovering never moves anything.
                Group {
                    if let hx = hoverX, !compact {
                        let t = start.addingTimeInterval(Double(hx / max(trackW, 1)) * now.timeIntervalSince(start))
                        Text(describe(at: t, now: now)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack {
                            if let first = history.first?.at, first > start {
                                Text("no data before \(Self.clock.string(from: first)) (app started)")
                            } else {
                                Text("\(Int(minutes)) min ago")
                            }
                            Spacer()
                            Text("now")
                        }
                        .foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: compact ? 8.5.pt : 10.5.pt))
                .frame(height: compact ? 11.pt : 14.pt)
                .padding(.leading, labelW + 6)
            }
        }
    }

    private func buildLanes(start: Date, now: Date) -> [Lane] {
        let samples = history
        func spans(_ value: (HistorySample) -> (key: String, color: Color, striped: Bool)?) -> [Bar] {
            var bars: [Bar] = []
            for (i, s) in samples.enumerated() {
                let end = i + 1 < samples.count ? samples[i + 1].at : now
                guard end > start, let v = value(s) else { continue }
                let b = Bar(start: max(s.at, start), end: end, color: v.color, striped: v.striped)
                if let last = bars.last, last.end == b.start, last.color == b.color, last.striped == b.striped {
                    bars[bars.count - 1] = Bar(start: last.start, end: b.end, color: b.color, striped: b.striped)
                } else {
                    bars.append(b)
                }
            }
            return bars
        }
        var lanes = [
            Lane(id: "out", label: "Output", bars: spans { s in
                s.gap ? nil : s.output.map { ($0.name, Self.color(for: $0.name), $0.isInCallMode) }
            }),
            // A headset mic that's recording is what causes call mode, so it stripes too.
            Lane(id: "in", label: "Mic", bars: spans { s in
                s.gap ? nil : s.input.map { ($0.name, Self.color(for: $0.name), $0.transport.isBluetooth && !s.recording.isEmpty) }
            }),
        ]
        let apps = Array(Set(samples.filter { $0.at > start || $0 == samples.last }.flatMap { $0.playing + $0.recording })).sorted()
        let limit = compact ? 2 : maxAppLanes
        for app in apps.prefix(limit) {
            lanes.append(Lane(id: "app-\(app)", label: app, bars: spans { s in
                if s.recording.contains(app) { return ("rec", .orange, false) }
                if s.playing.contains(app) { return ("play", .accentColor, false) }
                return nil
            }))
        }
        if apps.count > limit {
            lanes.append(Lane(id: "more", label: "+\(apps.count - limit) more", bars: []))
        }
        return lanes
    }

    private func describe(at t: Date, now: Date) -> String {
        let ago = Int(now.timeIntervalSince(t))
        let rel = ago < 5 ? "now" : ago < 60 ? "\(ago)s ago" : "\(ago / 60)m \(ago % 60)s ago"
        let when = ago < 5 ? rel : "\(Self.clockSeconds.string(from: t)) (\(rel))"
        guard let s = history.last(where: { $0.at <= t }) else { return "\(when): no data, Audio Doctor wasn't running" }
        if s.gap { return "\(when): the Mac was asleep" }
        let callMode = (s.output?.isInCallMode ?? false) ? " in call mode" : ""
        var parts = ["\(when): \(s.output?.name ?? "no output")\(s.output.map { " (\($0.formatLabel))" } ?? "")\(callMode)",
                     "mic \(s.input?.name ?? "none")"]
        if !s.playing.isEmpty { parts.append("playing: \(s.playing.joined(separator: ", "))") }
        if !s.recording.isEmpty { parts.append("recording: \(s.recording.joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }

    static let clockSeconds: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// A stable colour per device name, so a device keeps its colour across lanes and redraws.
    static func color(for name: String) -> Color {
        let palette: [Color] = [.teal, .indigo, .purple, .pink, .mint, .blue, .cyan, .brown]
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palette[Int(h % UInt32(palette.count))]
    }
}

private struct HoverTip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10.pt))
            .lineLimit(2)
            .padding(.horizontal, 7.pt).padding(.vertical, 4.pt)
            .frame(width: 220.pt, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6.pt).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 6.pt).strokeBorder(Color.secondary.opacity(0.2)))
    }
}

extension HistorySample: Equatable {
    static func == (a: HistorySample, b: HistorySample) -> Bool { a.at == b.at && a.sameRoute(as: b) }
}
