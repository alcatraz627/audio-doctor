import Foundation

/// The arithmetic behind the Levels card: turning raw sample loudness into
/// bar heights, splitting a spectrum into bars, judging the room against your
/// voice, and wording the one-line summary. Pure functions, so `--self-test`
/// can check them without audio hardware.
enum Levels {
    /// Bars in the "what you hear" spectrum, log-spaced from 50 Hz to 20 kHz.
    static let bandCount = 36
    static let lowHz: Double = 50
    static let highHz: Double = 20_000

    /// Loudness in dBFS from a block's root-mean-square sample value.
    static func db(rms: Float) -> Float {
        20 * log10(max(rms, 1e-7))
    }

    /// Map dBFS onto a 0...1 bar: -60 dB and quieter is empty, 0 dB is full.
    static func unit(db: Float, floor: Float = -60) -> Float {
        max(0, min(1, (db - floor) / -floor))
    }

    /// The value below which `p` of the samples fall (p in 0...1).
    static func percentile(_ xs: [Float], _ p: Float) -> Float {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[min(s.count - 1, max(0, Int(Float(s.count - 1) * p)))]
    }

    /// The mic to meter, or nil when no other app is recording from the
    /// current mic. Opening an idle mic is never allowed: on a Bluetooth
    /// headset that alone drops the headset into call mode.
    static func micToMeter(_ snap: AudioSnapshot) -> UInt32? {
        let id = snap.defaultInputID
        guard id != 0, snap.current(.input) != nil else { return nil }
        let othersRecording = snap.clients.contains { $0.isRecording && !$0.isSelf && $0.inputDeviceIDs.contains(id) }
        return othersRecording ? id : nil
    }

    /// Room noise and voice level from the last few seconds of mic loudness.
    struct MicStats: Equatable {
        var roomDB: Float
        var voiceDB: Float
        var clearance: Float { voiceDB - roomDB }
    }

    /// Needs about three seconds of 50 ms blocks before it says anything.
    static func micStats(blockDBs: [Float]) -> MicStats? {
        guard blockDBs.count >= 60 else { return nil }
        return MicStats(roomDB: percentile(blockDBs, 0.1), voiceDB: percentile(blockDBs, 0.9))
    }

    /// Frequency of the lower edge of each spectrum bar, plus the top edge.
    static func bandEdges() -> [Double] {
        (0...bandCount).map { lowHz * pow(highHz / lowHz, Double($0) / Double(bandCount)) }
    }

    /// Collapse FFT magnitudes (in dBFS, one per bin) into the spectrum bars,
    /// taking the loudest bin in each bar. Bars with no bin inside them borrow
    /// the nearest bin below, so low bars aren't left empty at coarse resolution.
    static func bands(binDBs: [Float], sampleRate: Double) -> [Float] {
        guard binDBs.count > 1, sampleRate > 0 else { return Array(repeating: 0, count: bandCount) }
        let binHz = sampleRate / 2 / Double(binDBs.count)
        let edges = bandEdges()
        return (0..<bandCount).map { b in
            let lo = Int(edges[b] / binHz), hi = Int(edges[b + 1] / binHz)
            guard lo < binDBs.count else { return 0 }
            let range = lo...max(lo, min(hi, binDBs.count - 1))
            return unit(db: binDBs[range].max() ?? -120, floor: -90)
        }
    }

    /// Index of the first spectrum bar a call-mode link can't carry, or nil
    /// when the output carries the whole range.
    static func cutBand(outputRate: Double) -> Int? {
        let top = outputRate / 2
        guard top > 0, top < highHz else { return nil }
        return bandEdges().firstIndex { $0 >= top }.map { min($0, bandCount) }
    }

    /// The other way from `unit`: how many dBFS a bar of this height stands for.
    static func db(unit: Float, floor: Float = -60) -> Int { Int((floor - unit * floor).rounded()) }

    /// The middle of one spectrum bar, in Hz.
    static func bandHz(_ i: Int) -> Double { lowHz * pow(highHz / lowHz, (Double(i) + 0.5) / Double(bandCount)) }

    /// What lives at this pitch, in the words a listener would use.
    static func pitchName(_ hz: Double) -> String {
        switch hz {
        case ..<250: return "bass"
        case ..<500: return "warmth"
        case ..<2_000: return "voice"
        case ..<4_000: return "clear speech"
        case ..<8_000: return "s, f and t"
        default: return "air"
        }
    }

    /// "240 Hz", "1.6 kHz".
    static func pitch(_ hz: Double) -> String {
        hz < 1_000 ? "\(Int((hz / 10).rounded()) * 10) Hz" : String(format: "%.1f kHz", hz / 1_000)
    }

    /// The one line under the card, saying what you hear and how clear the mic is.
    static func summary(output: DeviceInfo?, mic: MicStats?, micMetering: Bool, micInUse: Bool = false, outputBlocked: Bool) -> String {
        var parts: [String] = []
        if outputBlocked {
            parts.append("Allow System Audio Recording to see what's playing.")
        } else if let o = output, o.isInCallMode, o.sampleRate > 0 {
            parts.append("You hear up to \(khz(o.sampleRate / 2)) kHz, so voices lose their s, f and t.")
        } else if let o = output, o.sampleRate > 0 {
            parts.append("Full range: \(khz(o.sampleRate)) kHz \(o.channels >= 2 ? "stereo" : "mono").")
        }
        if let mic {
            parts.append("Your voice is \(Int(mic.clearance.rounded())) dB above the room.")
        } else if micMetering {
            parts.append("Measuring your mic")
        } else if micInUse {
            parts.append("An app is using the mic. No level from it.")
        } else {
            parts.append("The mic meter starts when an app uses the mic.")
        }
        return parts.joined(separator: " ")
    }

    static func khz(_ hz: Double) -> String {
        String(format: "%g", (hz / 100).rounded() / 10)
    }
}
