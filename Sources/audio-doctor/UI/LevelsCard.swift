import SwiftUI

/// The Levels card in the click panel: live output and mic meters, the last
/// 30 seconds of mic loudness against the room, and the spectrum of what is
/// playing with the part a call-mode headset drops marked in red.
struct LevelsCard: View {
    @ObservedObject var levels: LevelMonitor
    let output: DeviceInfo?

    var body: some View {
        let r = levels.reading
        VStack(alignment: .leading, spacing: Theme.s) {
            HStack {
                Text("LEVELS · LIVE").sectionLabel()
                Spacer()
                Text("peak hold 2 s").font(.system(size: 10.pt)).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: Theme.s, verticalSpacing: 7) {
                meterRow("Out L", r.left, r.peakLeft, help: "Left output level")
                meterRow("Out R", r.right, r.peakRight, help: "Right output level")
                GridRow {
                    Text("Mic").font(Theme.mono).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2.pt) {
                        SegmentMeter(level: r.mic, peak: r.micPeak, dim: !r.micMetering)
                        if let stats = r.micStats {
                            NoiseMarker(at: Levels.unit(db: stats.roomDB))
                        }
                    }
                    .hint(r.micMetering ? "Mic level, with the room noise marked" : "Mic level, live while an app uses the mic")
                }
            }
            if r.micMetering {
                MicHistory(points: r.micHistory, room: r.micStats.map { Levels.unit(db: $0.roomDB) })
                    .frame(height: 24.pt)
                HStack {
                    Text("mic · last 30 s")
                    Spacer()
                    Text("┄ room noise")
                }
                .font(Theme.mono).foregroundStyle(.tertiary)
            }

            HStack {
                Text("WHAT YOU HEAR").sectionLabel()
                Spacer()
                if let o = output, o.isInCallMode {
                    Text("call mode: up to \(Levels.khz(o.sampleRate / 2)) kHz").font(.system(size: 10.pt)).foregroundStyle(.red)
                } else if let o = output, o.sampleRate > 0 {
                    Text("\(Levels.khz(o.sampleRate)) kHz \(o.channels >= 2 ? "stereo" : "mono")")
                        .font(.system(size: 10.pt)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, Theme.xs)
            let cut = output.flatMap { $0.isInCallMode ? Levels.cutBand(outputRate: $0.sampleRate) : nil }
            Spectrum(bands: r.bands, cutBand: cut).frame(height: 44.pt)
                .hint(cut != nil ? "The red part is what a call-mode headset drops" : "Loudness from 50 Hz to 20 kHz")
            HStack {
                Text("50 Hz")
                Spacer()
                if let o = output, cut != nil { Text("\(Levels.khz(o.sampleRate / 2)) kHz").foregroundStyle(.red) }
                Spacer()
                Text("20 kHz")
            }
            .font(.system(size: 9.pt)).foregroundStyle(.tertiary)
            .hint(cut != nil ? "The red part is what a call-mode headset drops" : "Lowest and highest pitch shown")

            Text(Levels.summary(output: output, mic: r.micStats, micMetering: r.micMetering, outputBlocked: r.outputBlocked))
                .font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if r.outputBlocked {
                ActionButton(action: .openLink(.audioCapturePrivacy), primary: false) { SystemLink.audioCapturePrivacy.open() }
            }
        }
        .card()
    }

    private func meterRow(_ label: String, _ level: Float, _ peak: Float, help: String) -> some View {
        GridRow {
            Text(label).font(Theme.mono).foregroundStyle(.secondary)
            SegmentMeter(level: level, peak: peak, dim: false).hint(help)
        }
    }
}

/// A row of lit segments: teal, then orange, then red near full scale, with a
/// tick at the held peak. Dimmed when there is nothing to measure.
struct SegmentMeter: View {
    let level: Float
    let peak: Float
    let dim: Bool
    static let segments = 26

    var body: some View {
        Canvas { ctx, size in
            let n = Self.segments
            let w = size.width / CGFloat(n)
            for i in 0..<n {
                let frac = Float(i) / Float(n)
                let lit = !dim && frac < level
                let color: Color = !lit ? Theme.well.opacity(1)
                    : frac > 0.85 ? .red : frac > 0.7 ? .orange : Theme.teal
                let rect = CGRect(x: CGFloat(i) * w, y: 0, width: w - 2, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5.pt), with: .color(color))
            }
            if !dim, peak > 0.01 {
                let x = min(size.width - 2, size.width * CGFloat(peak))
                ctx.fill(Path(CGRect(x: x, y: -1, width: 2.pt, height: size.height + 2)), with: .color(.primary))
            }
        }
        .frame(height: 8.pt)
    }
}

/// A small triangle under the mic meter marking the room's noise floor.
private struct NoiseMarker: View {
    let at: Float

    var body: some View {
        GeometryReader { geo in
            Image(systemName: "arrowtriangle.up.fill")
                .font(.system(size: 6.pt)).foregroundStyle(.secondary)
                .offset(x: geo.size.width * CGFloat(at) - 3)
        }
        .frame(height: 7.pt)
    }
}

/// Mic loudness over the last 30 s as a filled line, with the room's noise
/// floor dashed across it.
private struct MicHistory: View {
    let points: [Float]
    let room: Float?

    var body: some View {
        Canvas { ctx, size in
            guard points.count > 1 else { return }
            let step = size.width / CGFloat(max(1, 85))
            var line = Path()
            for (i, v) in points.enumerated() {
                let p = CGPoint(x: CGFloat(i) * step, y: size.height * (1 - CGFloat(v)))
                i == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            var fill = line
            fill.addLine(to: CGPoint(x: CGFloat(points.count - 1) * step, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [Theme.teal.opacity(0.5), Theme.teal.opacity(0)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(Theme.teal), lineWidth: 1.2)
            if let room {
                let y = size.height * (1 - CGFloat(room))
                var dash = Path()
                dash.move(to: CGPoint(x: 0, y: y))
                dash.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(dash, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
    }
}

/// Spectrum bars from 50 Hz to 20 kHz. Bars from `cutBand` up are hatched in
/// red over a red wash: the range a call-mode headset can't carry.
private struct Spectrum: View {
    let bands: [Float]
    let cutBand: Int?

    var body: some View {
        Canvas { ctx, size in
            let n = bands.count
            guard n > 0 else { return }
            let w = size.width / CGFloat(n)
            if let cut = cutBand {
                let x = CGFloat(cut) * w
                ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: size.width - x, height: size.height), cornerRadius: 4.pt),
                         with: .color(.red.opacity(0.14)))
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(line, with: .color(.red), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            for (i, v) in bands.enumerated() {
                let h = max(2, size.height * CGFloat(v))
                let rect = CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: w - 2, height: h)
                let bar = Path(roundedRect: rect, cornerRadius: 1.2.pt)
                if let cut = cutBand, i >= cut {
                    ctx.fill(bar, with: .color(.red.opacity(0.25)))
                    ctx.stroke(bar, with: .color(.red.opacity(0.8)), lineWidth: 0.6)
                } else {
                    ctx.fill(bar, with: .linearGradient(Gradient(colors: [Theme.teal, Theme.indigo]),
                                                        startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: 0, y: 0)))
                }
            }
        }
    }
}
