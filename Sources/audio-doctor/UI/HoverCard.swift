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
                Text(top.title).font(.system(size: 11.pt, weight: .medium)).foregroundStyle(top.severity.color).lineLimit(2)
            }

            RouteGraph(snapshot: model.snapshot, settings: model.settings, compact: true)
                .padding(.vertical, Theme.xs)

            HStack(alignment: .top, spacing: 8.pt) {
                StatTile(title: "Output", value: out?.name ?? (model.hasRead ? "None" : "Checking"),
                         detail: out.map { "\($0.formatLabel) · \($0.transport.label)" } ?? (model.hasRead ? "Nothing selected" : ""),
                         gauge: model.outputVolumeSettable ? model.outputVolume : nil, muted: model.outputMuted,
                         alert: out?.isInCallMode == true || (out == nil && model.hasRead))
                StatTile(title: "Mic", value: input?.name ?? (model.hasRead ? "None" : "Checking"),
                         detail: input.map { "\($0.formatLabel) · \($0.transport.label)" } ?? (model.hasRead ? "Nothing selected" : ""),
                         gauge: nil, muted: false, alert: input == nil && model.hasRead)
            }
            .fixedSize(horizontal: false, vertical: true)   // both tiles as tall as the taller one

            VStack(alignment: .leading, spacing: 3.pt) {
                usageLine("Playing", model.snapshot.clients.filter { $0.isPlaying && $0.isNotable })
                usageLine("Recording", model.snapshot.clients.filter { $0.isRecording && $0.isNotable })
                if !model.snapshot.clientsAvailable {
                    Text("macOS isn't reporting which apps use audio").font(.system(size: 10.pt)).foregroundStyle(.orange)
                }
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
            tag("Observe only", .orange)
        } else if !model.settings.enabled {
            tag("Auto-heal off", .orange)
        } else if paused {
            tag("Paused", .orange)
        } else if !pinned.isEmpty {
            Label("Pinned \(pinned.map(\.rawValue).joined(separator: " + "))", systemImage: "pin.fill")
                .font(.system(size: 10.pt)).foregroundStyle(.orange)
        } else {
            tag("Automatic", .secondary)
        }
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 10.pt, weight: .medium)).foregroundStyle(c)
    }

    private func usageLine(_ label: String, _ apps: [ClientInfo]) -> some View {
        HStack(spacing: 6.pt) {
            Text(label.uppercased()).font(.system(size: 8.5.pt, weight: .semibold)).foregroundStyle(.tertiary)
                .frame(width: 62.pt, alignment: .leading)
            ForEach(apps.prefix(3)) { app in
                if let icon = AppIcon.image(for: app) { Image(nsImage: icon).resizable().frame(width: 14.pt, height: 14.pt) }
            }
            Text(apps.isEmpty ? (model.hasRead ? "nothing" : "checking") : apps.map(\.name).joined(separator: ", "))
                .font(.system(size: 11.pt)).foregroundStyle(apps.isEmpty ? .tertiary : .primary)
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
    let alert: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            Text(title.uppercased()).font(.system(size: 8.5.pt, weight: .semibold)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 12.pt, weight: .semibold)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.system(size: 9.5.pt)).foregroundStyle(alert ? Color.red : Color.secondary)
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
                    Text(muted ? "muted" : "\(Int(gauge * 100))%").font(.system(size: 8.5.pt).monospacedDigit())
                        .foregroundStyle(muted ? Color.orange : Color.secondary)
                }
                .padding(.top, 2.pt)
            }
        }
        .padding(Theme.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            .strokeBorder(alert ? Color.red.opacity(0.6) : Theme.stroke))
    }
}

/// The last five minutes of the output as one thin strip, a colour a device and
/// red for call mode, with now at the right. The sentence under it says the names.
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
