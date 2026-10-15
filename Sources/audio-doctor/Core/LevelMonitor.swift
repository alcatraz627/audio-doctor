import Accelerate
import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// Live loudness for the Levels card: what's playing (left, right and its
/// spectrum) and how loud the mic is against the room.
///
/// It runs only while the click panel is open. Output is read through a macOS
/// system-audio tap, which asks once for "System Audio Recording". The mic is
/// read only while another app is already recording from it, so metering never
/// opens a mic by itself (on a Bluetooth headset that would force call mode).
@MainActor
final class LevelMonitor: ObservableObject {
    struct Reading: Equatable {
        var left: Float = 0, right: Float = 0
        var peakLeft: Float = 0, peakRight: Float = 0
        var bands: [Float] = Array(repeating: 0, count: Levels.bandCount)
        var mic: Float = 0, micPeak: Float = 0
        /// Mic loudness over the last 30 s, oldest first, 0...1.
        var micHistory: [Float] = []
        var micStats: Levels.MicStats?
        var micMetering = false
        /// The tap runs but has delivered only digital silence while apps play:
        /// almost always the System Audio Recording permission being off.
        var outputBlocked = false
        var outputRunning = false

        /// A plausible mid-call reading, for `--capture` renders.
        static let sample: Reading = {
            var r = Reading(left: 0.62, right: 0.58, peakLeft: 0.7, peakRight: 0.66, mic: 0.74, micPeak: 0.8)
            r.bands = Levels.bandEdges().dropLast().map { f in
                Float(max(0.08, exp(-pow(log(f / 900), 2) / 3.2) * 0.95 + (f > 3000 && f < 9000 ? 0.22 : 0)))
            }
            r.micHistory = (0..<86).map { i in Float(0.15 + 0.55 * abs(sin(Double(i) / 4) * sin(Double(i) / 11))) }
            r.micStats = Levels.MicStats(roomDB: -71, voiceDB: -23)
            r.micMetering = true
            r.outputRunning = true
            return r
        }()
    }

    @Published private(set) var reading = Reading()

    private let model: DoctorModel
    private var subscription: AnyCancellable?
    private var output: OutputTap?
    private var mic: MicReader?
    /// The output the tap was last started for, even if starting failed, so a
    /// refused tap isn't retried on every refresh.
    private var outputDeviceID: UInt32?
    private var silentSince: Date?

    init(model: DoctorModel) {
        self.model = model
    }

    /// For renders and previews: a monitor showing a fixed reading, never started.
    init(model: DoctorModel, fixed: Reading) {
        self.model = model
        self.reading = fixed
    }

    func start() {
        guard subscription == nil else { return }
        subscription = model.$snapshot.sink { [weak self] snap in
            MainActor.assumeIsolated { self?.follow(snap) }
        }
        // macOS stops delivering output audio when nothing plays, so readings
        // just stop arriving. Let the bars fall on their own when that happens.
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settleIfQuiet() }
        }
        RunLoop.main.add(t, forMode: .common)
        settleTimer = t
    }

    private var settleTimer: Timer?
    private var lastOutputAt = Date.distantPast

    private func settleIfQuiet() {
        guard Date().timeIntervalSince(lastOutputAt) > 0.3 else { return }
        var r = reading
        r.left = 0
        r.right = 0
        r.bands = r.bands.map { $0 * 0.7 < 0.01 ? 0 : $0 * 0.7 }
        if Date().timeIntervalSince(peakAt.left) > 2 { r.peakLeft = 0 }
        if Date().timeIntervalSince(peakAt.right) > 2 { r.peakRight = 0 }
        if r != reading { reading = r }
    }

    func stop() {
        subscription = nil
        settleTimer?.invalidate()
        settleTimer = nil
        output?.stop()
        output = nil
        mic?.stop()
        mic = nil
        outputDeviceID = nil
        silentSince = nil
        reading = Reading()
    }

    /// Keep the output tap on the current output and the mic reader on a mic
    /// someone else is recording from; stop either when that no longer holds.
    private func follow(_ snap: AudioSnapshot) {
        if outputDeviceID != snap.defaultOutputID {
            output?.stop()
            outputDeviceID = snap.defaultOutputID
            let uid = snap.current(.output)?.uid
            // Readings arrive on the audio thread; hop to main before touching state.
            output = OutputTap.start(outputUID: uid) { [weak self] l, r, bands, silent in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.took(left: l, right: r, bands: bands, silent: silent) }
                }
            }
            reading.outputRunning = output != nil
        }
        let wanted = Levels.micToMeter(snap)
        if mic?.deviceID != wanted {
            mic?.stop()
            mic = wanted.flatMap { id in
                MicReader.start(deviceID: id) { [weak self] blockDB in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.took(micDB: blockDB) } }
                }
            }
            reading.micMetering = mic != nil
            reading.micHistory = []
            reading.micStats = nil
            micBlocks = []
        }
        // Silence only counts against permission while some app is playing.
        let playing = snap.clients.contains { $0.isPlaying && $0.isNotable }
        if !playing { silentSince = nil; reading.outputBlocked = false }
    }

    private var peakAt: (left: Date, right: Date) = (.distantPast, .distantPast)

    private func took(left: Float, right: Float, bands: [Float], silent: Bool) {
        let now = Date()
        lastOutputAt = now
        var r = reading
        r.left = left
        r.right = right
        // Peak ticks hold for two seconds, then fall with the level.
        if left >= r.peakLeft || now.timeIntervalSince(peakAt.left) > 2 { r.peakLeft = left; peakAt.left = now }
        if right >= r.peakRight || now.timeIntervalSince(peakAt.right) > 2 { r.peakRight = right; peakAt.right = now }
        // Bars rise at once and sink gently, so the spectrum reads instead of flickering.
        r.bands = zip(bands, r.bands).map { max($0, $1 * 0.82) }
        let appsPlaying = model.snapshot.clients.contains { $0.isPlaying && $0.isNotable }
        if silent && appsPlaying {
            silentSince = silentSince ?? now
            r.outputBlocked = now.timeIntervalSince(silentSince!) > 4
        } else {
            silentSince = nil
            r.outputBlocked = false
        }
        reading = r
    }

    /// Loudness of the last 30 s of 50 ms mic blocks, in dBFS.
    private var micBlocks: [Float] = []
    private var micPeakAt = Date.distantPast

    private func took(micDB: Float) {
        let now = Date()
        micBlocks.append(micDB)
        if micBlocks.count > 600 { micBlocks.removeFirst(micBlocks.count - 600) }
        var r = reading
        r.mic = Levels.unit(db: micDB)
        if r.mic >= r.micPeak || now.timeIntervalSince(micPeakAt) > 2 { r.micPeak = r.mic; micPeakAt = now }
        // 90 points across 30 s: the loudest block in each third of a second.
        r.micHistory = stride(from: 0, to: micBlocks.count, by: 7).map { i in
            Levels.unit(db: micBlocks[i..<min(i + 7, micBlocks.count)].max() ?? -120)
        }
        r.micStats = Levels.micStats(blockDBs: micBlocks)
        reading = r
    }
}

// MARK: - Output tap

/// A private system-audio tap and the hidden aggregate device that delivers it.
/// Callbacks arrive on a background queue, about 20 times a second.
private final class OutputTap: @unchecked Sendable {
    typealias Sink = @Sendable (_ left: Float, _ right: Float, _ bands: [Float], _ silent: Bool) -> Void

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "audio-doctor.levels.output", qos: .userInitiated)
    private let analyzer: SpectrumAnalyzer

    private init(sampleRate: Double) {
        analyzer = SpectrumAnalyzer(sampleRate: sampleRate)
    }

    static func start(outputUID: String?, sink: @escaping Sink) -> OutputTap? {
        guard #available(macOS 14.2, *) else { return nil }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        desc.name = "Audio Doctor levels"
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else { return nil }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = CA.address(kAudioTapPropertyFormat)
        AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &format)
        let me = OutputTap(sampleRate: format.mSampleRate > 0 ? format.mSampleRate : 48_000)
        me.tapID = tap

        var config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Audio Doctor Levels",
            kAudioAggregateDeviceUIDKey: "\(LevelMonitor.hiddenDevicePrefix).\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        // The output device only lends its clock; nothing is played through it.
        if let outputUID {
            config[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            config[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
        }
        var agg = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &agg) == noErr else {
            me.stop()
            return nil
        }
        me.aggregateID = agg

        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let analyzer = me.analyzer
        let status = AudioDeviceCreateIOProcIDWithBlock(&me.procID, agg, me.queue) { _, input, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, let data = first.mData else { return }
            let floats = data.assumingMemoryBound(to: Float.self)
            var left: [Float], right: [Float]
            if interleaved {
                let channels = max(1, Int(first.mNumberChannels))
                let frames = Int(first.mDataByteSize) / 4 / channels
                left = (0..<frames).map { floats[$0 * channels] }
                right = channels > 1 ? (0..<frames).map { floats[$0 * channels + 1] } : left
            } else {
                let frames = Int(first.mDataByteSize) / 4
                left = Array(UnsafeBufferPointer(start: floats, count: frames))
                if list.count > 1, let d2 = list[1].mData {
                    right = Array(UnsafeBufferPointer(start: d2.assumingMemoryBound(to: Float.self), count: frames))
                } else {
                    right = left
                }
            }
            if let out = analyzer.feed(left: left, right: right) {
                sink(out.left, out.right, out.bands, out.silent)
            }
        }
        guard status == noErr, let proc = me.procID, AudioDeviceStart(agg, proc) == noErr else {
            me.stop()
            return nil
        }
        return me
    }

    func stop() {
        if let proc = procID {
            AudioDeviceStop(aggregateID, proc)
            AudioDeviceDestroyIOProcID(aggregateID, proc)
            procID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}

/// Turns blocks of stereo samples into a level per channel and spectrum bars,
/// emitting about 20 readings a second. Used only on the tap's queue.
private final class SpectrumAnalyzer: @unchecked Sendable {
    struct Output { var left: Float; var right: Float; var bands: [Float]; var silent: Bool }

    private let sampleRate: Double
    private let n = 2048
    private let fft: vDSP.FFT<DSPSplitComplex>?
    private let window: [Float]
    private var ring: [Float] = []
    private var sumL: Float = 0, sumR: Float = 0, count = 0
    private var anyNonZero = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        fft = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 2048, isHalfWindow: false)
    }

    func feed(left: [Float], right: [Float]) -> Output? {
        for i in 0..<left.count {
            sumL += left[i] * left[i]
            sumR += right[i] * right[i]
            if left[i] != 0 || right[i] != 0 { anyNonZero = true }
            ring.append((left[i] + right[i]) / 2)
        }
        count += left.count
        if ring.count > n { ring.removeFirst(ring.count - n) }
        guard Double(count) >= sampleRate / 20 else { return nil }
        let out = Output(left: Levels.unit(db: Levels.db(rms: sqrt(sumL / Float(count)))),
                         right: Levels.unit(db: Levels.db(rms: sqrt(sumR / Float(count)))),
                         bands: spectrum(), silent: !anyNonZero)
        sumL = 0; sumR = 0; count = 0; anyNonZero = false
        return out
    }

    private func spectrum() -> [Float] {
        guard let fft, ring.count == n else { return Array(repeating: 0, count: Levels.bandCount) }
        let windowed = vDSP.multiply(ring, window)
        var real = [Float](repeating: 0, count: n / 2), imag = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBytes { wb in
                    vDSP_ctoz(wb.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2))
                }
                fft.forward(input: split, output: &split)
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(n / 2))
            }
        }
        // Scale so a full-scale sine reads about 0 dBFS (the real FFT doubles, Hann halves).
        let scale = 1 / Float(n)
        let dbs = mags.map { 20 * log10(max($0 * scale, 1e-9)) }
        return Levels.bands(binDBs: dbs, sampleRate: sampleRate)
    }
}

// MARK: - Mic reader

/// Reads a mic another app already has open, in 50 ms blocks.
private final class MicReader: @unchecked Sendable {
    let deviceID: UInt32
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "audio-doctor.levels.mic", qos: .userInitiated)
    private var sum: Float = 0, count = 0

    private init(deviceID: UInt32) { self.deviceID = deviceID }

    static func start(deviceID: UInt32, sink: @escaping @Sendable (Float) -> Void) -> MicReader? {
        let me = MicReader(deviceID: deviceID)
        let rate = CA.value(deviceID, CA.address(kAudioDevicePropertyNominalSampleRate), as: Float64.self) ?? 48_000
        let block = max(1, Int(rate * 0.05))
        let status = AudioDeviceCreateIOProcIDWithBlock(&me.procID, deviceID, me.queue) { [me] _, input, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, let data = first.mData else { return }
            let channels = max(1, Int(first.mNumberChannels))
            let floats = data.assumingMemoryBound(to: Float.self)
            let frames = Int(first.mDataByteSize) / 4 / channels
            for i in 0..<frames {
                let s = floats[i * channels]
                me.sum += s * s
                me.count += 1
                if me.count == block {
                    sink(Levels.db(rms: sqrt(me.sum / Float(block))))
                    me.sum = 0
                    me.count = 0
                }
            }
        }
        guard status == noErr, let proc = me.procID, AudioDeviceStart(deviceID, proc) == noErr else {
            me.stop()
            return nil
        }
        return me
    }

    func stop() {
        guard let proc = procID else { return }
        AudioDeviceStop(deviceID, proc)
        AudioDeviceDestroyIOProcID(deviceID, proc)
        procID = nil
    }
}

extension LevelMonitor {
    /// UID prefix of the hidden device the output tap creates. The device list
    /// skips it, so the app never shows it or switches to it.
    nonisolated static var hiddenDevicePrefix: String { "dev.audio-doctor.levels" }
}
