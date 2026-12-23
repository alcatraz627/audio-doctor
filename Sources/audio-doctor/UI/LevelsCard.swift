import SwiftUI

/// The Levels card in the click panel: live output and mic meters, the last
/// 30 seconds of mic loudness against its noise floor, and the spectrum of what is
/// playing with the part the output's format drops marked.
///
/// The pointer on any of them reads it out, in the corner that otherwise says
/// what the section is.
struct LevelsCard: View {
    @ObservedObject var levels: LevelMonitor
    let output: DeviceInfo?
    /// Set while the output is in call mode: it colours the part that is dropped.
    let call: AudioSnapshot.CallState?
    @State private var spot: Spot?

    /// What the pointer is on.
    enum Spot: Equatable {
        case left, right, mic
        case band(Int)
        /// A place on the mic strip, counted from its left end.
        case moment(Int)
    }

    init(levels: LevelMonitor, output: DeviceInfo?, call: AudioSnapshot.CallState?, spot: Spot? = nil) {
        self.levels = levels
        self.output = output
        self.call = call
        _spot = State(initialValue: spot)
    }

    private var cut: Int? { output.flatMap { Levels.cutBand(outputRate: $0.sampleRate) } }
    private var tint: Color { call?.ink ?? Theme.amber }

    var body: some View {
        let f = levels.facts
        VStack(alignment: .leading, spacing: Theme.s) {
            HStack {
                Text(f.output == .live ? "LEVELS · LIVE" : f.output == .starting ? "LEVELS · STARTING" : "LEVELS").sectionLabel()
                Spacer()
                if let spot, [.left, .right, .mic].contains(spot) {
                    Readout(levels: levels, spot: spot, cut: cut, tint: tint)
                } else {
                    Text("peak hold 2 s").font(Theme.small).foregroundStyle(Theme.quiet)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: Theme.s, verticalSpacing: 7.pt) {
                if f.output == .unavailable || f.output == .blocked {
                    GridRow(alignment: f.output == .blocked ? .top : .center) {
                        Text("Out").font(Theme.mono).foregroundStyle(.secondary)
                        noOutput(f.output)
                    }
                } else {
                    meter("Out L", .left, .left, help: "Left output level")
                    meter("Out R", .right, .right, help: "Right output level")
                }
                meter("Mic", .mic, .mic, help: f.micMetering ? "Mic level, with its estimated noise floor marked" : "Mic level, live while an app uses the mic",
                      floor: f.micStats.map { Levels.unit(db: $0.floorDB) })
            }
            if f.micMetering {
                VStack(spacing: 3.pt) {
                    MicStrip(levels: levels, floor: f.micStats.map { Levels.unit(db: $0.floorDB) },
                             pointed: { if case .moment(let i) = spot { return i }; return nil }())
                        .frame(height: 26.pt)
                        .overlay { Slots(count: LevelMonitor.moments) { set($0.map(Spot.moment), over: isMoment) } }
                        .accessibilityLabel("Mic loudness over the last 30 seconds")
                    HStack {
                        if isMoment(spot), let spot {
                            Readout(levels: levels, spot: spot, cut: cut, tint: tint)
                            Spacer()
                        } else {
                            Text("mic · last 30 s")
                            Spacer()
                            Text("┄ estimated noise floor")
                        }
                    }
                    .font(Theme.mono).foregroundStyle(Theme.quiet)
                    .frame(height: 13.pt)
                }
                .padding(.top, 3.pt)
                .transition(.opacity)
            }

            HStack {
                Text("WHAT YOU HEAR").sectionLabel()
                Spacer()
                if isBand(spot), let spot {
                    Readout(levels: levels, spot: spot, cut: cut, tint: tint)
                } else if let words = output.flatMap(Levels.bandwidth) {
                    Text(words).font(Theme.small).foregroundStyle(cut == nil ? Theme.quiet : tint)
                }
            }
            .padding(.top, Theme.xs)
            Spectrum(levels: levels, cut: cut, stuck: call == .stuck, pointed: { if case .band(let i) = spot { return i }; return nil }())
                .frame(height: 48.pt)
                .overlay { Slots(count: Levels.bandCount) { set($0.map(Spot.band), over: isBand) } }
                .hint(cut != nil ? "The marked part is what this format drops" : "Loudness from 50 Hz to 20 kHz")
                .accessibilityLabel("Loudness by pitch")
            PitchAxis(cut: output.flatMap { cut == nil ? nil : $0.sampleRate / 2 }, tint: tint)

            Text(Levels.summary(mic: f.micStats, micMetering: f.micMetering, micInUse: f.micInUse))
                .font(Theme.small).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
        .animation(Motion.slow, value: f.micMetering)
    }

    /// In place of the two output meters, which would show silence nobody measured.
    @ViewBuilder private func noOutput(_ state: LevelMonitor.OutputState) -> some View {
        if state == .blocked {
            VStack(alignment: .leading, spacing: 5.pt) {
                Text("No reading").font(Theme.small)
                ActionButton(action: .openLink(.audioCapturePrivacy), primary: false) { SystemLink.audioCapturePrivacy.open() }
            }
        } else {
            HStack(spacing: Theme.s) {
                Text("Level unavailable").font(Theme.small).lineLimit(1)
                Spacer(minLength: 0)
                ChipButton(title: "Retry", symbol: "arrow.clockwise", tint: .primary) { levels.retryOutput() }
            }
        }
    }

    private func isBand(_ s: Spot?) -> Bool { if case .band = s { return true }; return false }
    private func isMoment(_ s: Spot?) -> Bool { if case .moment = s { return true }; return false }

    /// Leaving one part can be told after entering the next, so a part only clears its own spot.
    private func set(_ new: Spot?, over mine: (Spot?) -> Bool) {
        if new != nil || mine(spot) { spot = new }
    }

    private func meter(_ label: String, _ source: SegmentMeter.Source, _ mine: Spot, help: String, floor: Float? = nil) -> some View {
        GridRow {
            Text(label).font(Theme.mono).foregroundStyle(spot == mine ? .primary : .secondary)
            SegmentMeter(live: (levels, source))
                .frame(height: 8.pt)
                .padding(.vertical, 3.5.pt)   // a taller place to point at than the meter itself
                .contentShape(Rectangle())
                .onHover { inside in set(inside ? mine : nil) { $0 == mine } }
                .hint(help)
                .padding(.vertical, -3.5.pt)
                .overlay(alignment: .bottomLeading) { if let floor { NoiseMarker(at: floor).offset(y: 8.pt) } }
                .accessibilityLabel(help)
        }
    }
}

/// Splits its width into equal slots and says which one the pointer is in.
private struct Slots: View {
    let count: Int
    let at: (Int?) -> Void

    var body: some View {
        GeometryReader { geo in
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): at(min(count - 1, max(0, Int(p.x / max(1, geo.size.width) * CGFloat(count)))))
                    case .ended: at(nil)
                    }
                }
        }
    }
}

/// The reading under the pointer. Four times a second is as fast as a number can be read.
private struct Readout: View {
    let levels: LevelMonitor
    let spot: LevelsCard.Spot
    let cut: Int?
    let tint: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(spot.words(levels.reading, cut: cut)).font(.system(size: 10.5.pt, weight: .medium).monospacedDigit())
                .foregroundStyle(spot.isLost(cut: cut) ? tint : Color.primary).lineLimit(1)
        }
    }
}

extension LevelsCard.Spot {
    /// A pitch that the output's format drops.
    func isLost(cut: Int?) -> Bool { if case .band(let i) = self, let cut { return i >= cut }; return false }

    /// What the reading says at this spot.
    @MainActor func words(_ r: LevelMonitor.Reading, cut: Int?) -> String {
        // A zero is silence only when something was listening.
        let heard = r.output == .live
        func meter(_ v: Float, _ peak: Float, measured: Bool = true) -> String {
            !measured ? "not measured" : v <= 0 && peak <= 0 ? "silent" : "\(Levels.db(unit: v)) dB, peak \(Levels.db(unit: peak))"
        }
        switch self {
        case .left: return "left " + meter(r.left, r.peakLeft, measured: heard)
        case .right: return "right " + meter(r.right, r.peakRight, measured: heard)
        case .mic: return r.micMetering ? "mic " + meter(r.mic, r.micPeak)
            : r.micInUse ? "mic in use, no level" : r.appsKnown ? "no app is using the mic" : "app activity unavailable"
        case .band(let i):
            let hz = Levels.bandHz(i), v = r.bands.indices.contains(i) ? r.bands[i] : 0
            let level = isLost(cut: cut) ? "unavailable" : !heard ? "not measured" : v <= 0.01 ? "silent" : "\(Levels.db(unit: v, floor: -90)) dB"
            return "\(Levels.pitch(hz)) · \(Levels.pitchName(hz)) · \(level)"
        case .moment(let slot):
            let ago = Int((Double(LevelMonitor.moments - 1 - slot) * LevelMonitor.momentSeconds).rounded())
            let when = ago == 0 ? "now" : "\(ago) s ago"
            let i = slot - (LevelMonitor.moments - r.micHistory.count)
            guard r.micHistory.indices.contains(i) else { return "\(when) · not measured" }
            let db = Int(r.micHistory[i].rounded())
            guard let floor = r.micStats.map({ Int($0.floorDB.rounded()) }) else { return "\(when) · \(db) dB" }
            return db - floor < 4 ? "\(when) · noise floor" : "\(when) · \(db - floor) dB above the noise floor"
        }
    }
}

/// Pitches under the spectrum, each where it falls.
private struct PitchAxis: View {
    /// Where the output stops, in Hz, when that is inside the range.
    let cut: Double?
    let tint: Color
    private static let marks: [Double] = [50, 200, 1_000, 5_000, 20_000]

    var body: some View {
        GeometryReader { geo in
            ForEach(shown, id: \.self) { hz in
                let part = log(hz / Levels.lowHz) / log(Levels.highHz / Levels.lowHz)
                Text(hz < 1_000 ? "\(Int(hz)) Hz" : "\(Levels.khz(hz)) kHz")
                    .foregroundStyle(hz == cut ? tint : Theme.quiet)
                    .fixedSize()
                    .frame(width: 0, alignment: part < 0.01 ? .leading : part > 0.99 ? .trailing : .center)
                    .offset(x: geo.size.width * CGFloat(part))
            }
        }
        .font(Theme.small)
        .frame(height: 13.pt)
    }

    /// The coloured mark takes the place of any grey one it would touch.
    private var shown: [Double] {
        guard let cut else { return Self.marks }
        return Self.marks.filter { abs(log($0 / cut)) > 1.2 } + [cut]
    }
}

/// A small triangle under the mic meter marking the mic's estimated noise floor.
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
