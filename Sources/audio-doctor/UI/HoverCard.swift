import ClaudeMacKit
import SwiftUI

/// The glanceable card shown while hovering the menu-bar icon: health, the
/// live sound flow, the two devices in use, who is using audio, and what
/// happened over the last few minutes.
struct HoverCard: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        let out = model.snapshot.current(.output)
        let input = model.snapshot.current(.input)
        VStack(alignment: .leading, spacing: 10.pt) {
            HStack {
                if model.slowRead && !model.readStuck {
                    ProgressView().controlSize(.mini)
                    Text("Reading devices").font(.system(size: 11.pt)).foregroundStyle(.secondary)
                } else {
                    HealthLine(findings: model.findings, checking: !model.hasRead)
                }
                Spacer()
                modeLabel
            }
            if model.readStuck {
                Banner(symbol: "exclamationmark.triangle", text: DoctorModel.stuckReadAdvice, tint: .orange)
            }
            if let top = model.findings.first(where: { $0.severity >= .warn }) {
                // The line above names it when there is only one, so this one goes on to the cause.
                if Diagnosis.isNamed(top, in: model.findings), model.hasRead {
                    Text(top.detail).font(.system(size: 11.pt)).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(top.title).font(.system(size: 11.pt, weight: .medium)).foregroundStyle(top.severity.ink).lineLimit(2)
                }
            }

            RouteGraph(snapshot: model.snapshot, settings: model.settings, compact: true)
                .padding(.vertical, Theme.xs)

            HStack(alignment: .top, spacing: 8.pt) {
                // Each under its own end of the picture above.
                StatTile(title: "Mic", value: input?.name ?? (model.hasRead ? "None" : "Checking"),
                         detail: input.map { "\($0.transport.label)\n\($0.formatLabel)" } ?? (model.hasRead ? "Nothing selected" : ""),
                         gauge: nil, muted: false,
                         alert: input.map { model.snapshot.callState($0)?.ink } ?? (model.hasRead ? Severity.warn.ink : nil))
                StatTile(title: "Output", value: out?.name ?? (model.hasRead ? "None" : "Checking"),
                         detail: out.map { "\($0.transport.label)\n\($0.formatLabel)" } ?? (model.hasRead ? "Nothing selected" : ""),
                         gauge: model.outputVolumeSettable ? model.outputVolume : nil, muted: model.outputMuted,
                         alert: out.map { model.snapshot.callState($0)?.ink } ?? (model.hasRead ? Severity.bad.ink : nil))
            }
            .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller one

            VStack(alignment: .leading, spacing: 3.pt) {
                usageLine("Playing", model.snapshot.clients.filter { $0.isPlaying && $0.isNotable })
                usageLine("Recording", model.snapshot.clients.filter { $0.isRecording && $0.isNotable })
            }

            Divider().opacity(0.5)
            // These speak of "ago", so they are the one part that is drawn again as time passes.
            TimelineView(.periodic(from: .now, by: 5)) { tl in
                VStack(alignment: .leading, spacing: 5.pt) {
                    RouteStrip(history: model.history, now: tl.date).frame(height: 7.pt)
                    // Nothing changed and nothing was fixed: the strip and the tiles already say it.
                    ForEach([RouteStory.changes(model.history, minutes: 5, now: tl.date), lastHealText].compactMap { $0 }, id: \.self) { line in
                    Text(line).font(.system(size: 10.5.pt)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12.pt)
        .frame(width: 320.pt)
        // The card ignores the mouse, so it can show no tooltip and no hint line.
        .environment(\.hintMedium, .none)
        .background(VisualEffect(material: .toolTip, cornerRadius: 14.pt))
        .overlay(RoundedRectangle(cornerRadius: 14.pt, style: .continuous).strokeBorder(Theme.stroke))
    }

    @ViewBuilder private var modeLabel: some View {
        let paused = model.findings.contains { $0.id.hasPrefix("paused-") }
        let pinned = Direction.allCases.filter { model.overrides[$0] != nil }
        if model.observeOnly {
            tag("Observe only", Theme.amber)
        } else if !model.settings.enabled {
            tag("Auto-heal off", Theme.amber)
        } else if paused {
            tag("Paused", Theme.amber)
        } else if !pinned.isEmpty {
            Label("Pinned \(pinned.map(\.rawValue).joined(separator: " + "))", systemImage: "pin.fill")
                .font(Theme.small).foregroundStyle(Theme.amber)
        } else {
            tag("Automatic", .secondary)
        }
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 10.5.pt, weight: .medium)).foregroundStyle(c)
    }

    private func usageLine(_ label: String, _ apps: [ClientInfo]) -> some View {
        HStack(spacing: 6.pt) {
            Text(label.uppercased()).sectionLabel().frame(width: 74.pt, alignment: .leading)
            ForEach(apps.prefix(3)) { app in
                if let icon = AppIcon.image(for: app) { Image(nsImage: icon).resizable().frame(width: 14.pt, height: 14.pt) }
            }
            Text(apps.isEmpty ? (!model.hasRead ? "checking" : model.snapshot.clientsAvailable ? "nothing" : "unknown") : apps.map(\.name).joined(separator: ", "))
                .font(.system(size: 11.pt)).foregroundStyle(apps.isEmpty ? Theme.quiet : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 15.pt)
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private var lastHealText: String? {
        guard let h = model.lastHeal else { return nil }
        let ago = Int(Date().timeIntervalSince(h.at))
        let when = ago < 60 ? "\(ago) s ago" : ago < 3600 ? "\(ago / 60) min ago" : "\(ago / 3600) h ago"
        return "Last fix \(when) (\(Self.clock.string(from: h.at))): \(h.text)"
    }
}

/// One device's headline numbers, with an optional volume gauge.
struct StatTile: View {
    let title: String
    let value: String
    let detail: String
    let gauge: Float?
    let muted: Bool
    /// Set when something is off with it: the colour of how much.
    let alert: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            Text(title.uppercased()).sectionLabel()
            Text(value).font(.system(size: 12.pt, weight: .semibold)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(Theme.small).foregroundStyle(alert ?? Theme.quiet)
                .fixedSize(horizontal: false, vertical: true)
            if let gauge {
                HStack(spacing: 4.pt) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15))
                            Capsule().fill(muted ? AnyShapeStyle(Color.secondary.opacity(0.4)) : AnyShapeStyle(Theme.brand))
                                .frame(width: geo.size.width * CGFloat(gauge))
                        }
                    }
                    .frame(height: 3.pt)
                    Text(muted ? "muted" : "\(Int(gauge * 100))%").font(Theme.mono)
                        .foregroundStyle(muted ? Theme.amber : Color.secondary)
                }
                .padding(.top, 2.pt)
            }
        }
        .padding(Theme.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            .strokeBorder(alert?.opacity(0.6) ?? Theme.stroke))
    }
}

/// The last five minutes of the output as one thin strip, a colour a device,
/// amber for a call and red for a stuck headset, with now at the right. The sentence under it says the names.
struct RouteStrip: View {
    let history: [HistorySample]
    let now: Date

    var body: some View {
        let scale = TimeScale(end: now, minutes: 5)
        let lane = TimelineLane.build(history, scale: scale, most: 0).first
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.secondary.opacity(0.14)
                ForEach(lane?.bars ?? [], id: \.start) { b in
                    let r = scale.span(b.start, b.end, geo.size.width)
                    b.color.opacity(0.85).frame(width: max(1.5, r.width - 1)).offset(x: r.x)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}

/// Turns recent history into one readable sentence.
enum RouteStory {
    /// The same sentence, only when the output changed in that time.
    static func changes(_ history: [HistorySample], minutes: Double, now: Date = Date()) -> String? {
        let s = lastMinutes(history, minutes: minutes, now: now)
        return s.contains(" → ") ? s : nil
    }

    static func lastMinutes(_ history: [HistorySample], minutes: Double, now: Date = Date()) -> String {
        let start = now.addingTimeInterval(-minutes * 60)
        guard let first = history.first else { return "No history yet." }
        // Spans of output state, merged when consecutive spans read the same.
        var spans: [(label: String, seconds: TimeInterval)] = []
        for (i, s) in history.enumerated() {
            let end = i + 1 < history.count ? history[i + 1].at : now
            guard end > start else { continue }
            let secs = end.timeIntervalSince(max(s.at, start))
            let label = s.gap ? "asleep" : s.output.map { $0.isInCallMode ? "\($0.name) in call mode" : $0.name } ?? "no output"
            if let last = spans.last, last.label == label {
                spans[spans.count - 1].seconds += secs
            } else {
                spans.append((label, secs))
            }
        }
        let since = first.at > start ? "Since Audio Doctor started" : "Last \(Int(minutes)) min"
        if spans.count <= 1 { return "\(since): steady on \(spans.first?.label ?? "nothing")." }
        let parts = spans.suffix(4).map { "\($0.label) \(Diagnosis.duration($0.seconds))" }
        return "\(since): " + parts.joined(separator: " → ")
    }
}
