import Accelerate
import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import Foundation

/// Live loudness for the Levels card: what's playing (left, right and its
/// spectrum) and how loud the mic is against its noise floor.
///
/// It runs only while the click panel is open. Output is read through a macOS
/// system-audio tap, which asks once for "System Audio Recording". The mic is
/// read only while another app is already recording from it, so metering never
/// opens a mic by itself (on a Bluetooth headset that would force call mode).
///
/// Readings arrive twenty times a second. They go to `ticks`, which only the
/// meters listen to; the card's words follow `facts`, which change a few times
/// a minute. Publishing every reading redrew the whole card each time.
@MainActor
final class LevelMonitor: ObservableObject {
    struct Reading: Equatable {
        var left: Float = 0, right: Float = 0
        var peakLeft: Float = 0, peakRight: Float = 0
        var bands: [Float] = Array(repeating: 0, count: Levels.bandCount)
        var mic: Float = 0, micPeak: Float = 0
        /// Mic loudness over the last 30 s in dBFS, oldest first, one point for each `momentSeconds`.
        var micHistory: [Float] = []
        var micStats: Levels.MicStats?
        var micMetering = false
        /// Another app is recording from the mic, whether or not it can be metered.
        var micInUse = false
        /// The tap runs but has delivered only digital silence while apps play:
        /// almost always the System Audio Recording permission being off.
        var outputBlocked = false
        var outputRunning = false
        /// The tap was asked for and could not be opened.
        var outputFailed = false
        /// False when macOS won't say which apps use sound, so an unused mic can't be told from a used one.
        var appsKnown = true

        /// How the output meter is doing. Only `live` makes a zero mean silence.
        var output: OutputState { outputBlocked ? .blocked : outputRunning ? .live : outputFailed ? .unavailable : .starting }

        /// A plausible mid-call reading, for `--capture` renders.
        static let sample: Reading = {
            var r = Reading(left: 0.62, right: 0.58, peakLeft: 0.7, peakRight: 0.66, mic: 0.74, micPeak: 0.8)
            r.bands = Levels.bandEdges().dropLast().map { f in
                Float(max(0.08, exp(-pow(log(f / 900), 2) / 3.2) * 0.95 + (f > 3000 && f < 9000 ? 0.22 : 0)))
            }
            r.micHistory = (0..<moments).map { i in Float(-51 + 33 * abs(sin(Double(i) / 4) * sin(Double(i) / 11))) }
            r.micStats = Levels.MicStats(floorDB: -48, loudDB: -23)
            r.micMetering = true
            r.micInUse = true
            r.outputRunning = true
            return r
        }()

        /// The same sound with no app on the mic.
        static let playingOnly: Reading = {
            var r = Reading()
            (r.left, r.right, r.peakLeft, r.peakRight, r.bands, r.outputRunning) = (sample.left, sample.right, sample.peakLeft, sample.peakRight, sample.bands, true)
            return r
        }()
    }

    enum OutputState { case starting, live, unavailable, blocked }

    /// The slow part of a reading: what the card says in words.
    struct Facts: Equatable {
        var micMetering = false, micInUse = false
        var output = OutputState.starting
        var micStats: Levels.MicStats?

        init(_ r: Reading = Reading()) {
            (micMetering, micInUse, output) = (r.micMetering, r.micInUse, r.output)
            micStats = r.micStats.map { .init(floorDB: $0.floorDB.rounded(), loudDB: $0.loudDB.rounded()) }
        }
    }

    /// How much sound one point of `micHistory` covers, and how many points make 30 s.
    static let blocksPerMoment = 7
    static let momentSeconds = 0.05 * Double(blocksPerMoment)
    static let moments = 86

    private(set) var reading = Reading()
    let ticks = PassthroughSubject<Reading, Never>()
    @Published private(set) var facts = Facts()

    private let model: DoctorModel
    private var subscription: AnyCancellable?
    private var output: LevelSource?
    private var mic: LevelSource?
    /// The devices last asked for, even if opening one failed, so a refused
    /// tap isn't retried on every refresh.
    private var outputDeviceID: UInt32?, micDeviceID: UInt32?
    /// Where each one is opened and closed. Opening waits for as long as macOS has a
    /// permission question on screen: that never holds up the app, and with a queue
    /// each, it never keeps the other one running after the panel has closed.
    private let outputQueue = DispatchQueue(label: "audio-doctor.levels.output.open", qos: .userInitiated)
    private let micQueue = DispatchQueue(label: "audio-doctor.levels.mic.open", qos: .userInitiated)
    /// The real devices; the self-test puts slow ones here.
    var openOutput: @Sendable (String?, @escaping OutputSink) -> LevelSource? = { OutputTap.start(outputUID: $0, sink: $1) }
    var openMic: @Sendable (UInt32, @escaping @Sendable (Float) -> Void) -> LevelSource? = { MicReader.start(deviceID: $0, sink: $1) }
    var micAllowed: @Sendable () -> Bool = { MicReader.allowed() }
    private var silentSince: Date?

    init(model: DoctorModel) {
        self.model = model
    }

    /// For renders and previews: a monitor showing a fixed reading, never started.
    init(model: DoctorModel, fixed: Reading) {
        self.model = model
        self.reading = fixed
        self.facts = Facts(fixed)
    }

    private func show(_ r: Reading) {
        guard r != reading else { return }
        reading = r
        ticks.send(r)
        let f = Facts(r)
        if f != facts { facts = f }
    }

    func start() {
        guard subscription == nil else { return }
        subscription = model.$snapshot.sink { [weak self] snap in
            MainActor.assumeIsolated { self?.follow(snap) }
        }
    }

    // macOS stops delivering output audio when nothing plays, so readings just
    // stop arriving. This runs from the first sound until the bars have fallen.
    private var settleTimer: Timer?
    private var lastOutputAt = Date.distantPast

    private func watchForQuiet() {
        guard settleTimer == nil else { return }
        let t = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.settleIfQuiet() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        settleTimer = t
    }

    private func settleIfQuiet() {
        guard Date().timeIntervalSince(lastOutputAt) > 0.3 else { return }
        var r = reading
        r.left = 0
        r.right = 0
        r.bands = Array(repeating: 0, count: Levels.bandCount)
        if Date().timeIntervalSince(peakAt.left) > 2 { r.peakLeft = 0 }
        if Date().timeIntervalSince(peakAt.right) > 2 { r.peakRight = 0 }
        show(r)
        if r.peakLeft == 0, r.peakRight == 0 {
            settleTimer?.invalidate()
            settleTimer = nil
        }
    }

    func stop() {
        subscription = nil
        settleTimer?.invalidate()
        settleTimer = nil
        close(&output, on: outputQueue)
        close(&mic, on: micQueue)
        outputDeviceID = nil
        micDeviceID = nil
        silentSince = nil
        show(Reading())
    }

    private func close(_ source: inout LevelSource?, on queue: DispatchQueue) {
        guard let old = source else { return }
        source = nil
        queue.async { old.stop() }
    }

    /// Opens a source out of the way, and hands it over only if it is still wanted.
    /// `allowed` may wait for the person to answer, so what is wanted is asked again
    /// after it: a headset mic opened for a moment is enough to force call mode.
    private func open(on queue: DispatchQueue, allowed: @escaping @Sendable () -> Bool = { true }, _ make: @escaping @Sendable () -> LevelSource?,
                      stillWanted: @escaping @MainActor () -> Bool, then: @escaping @MainActor (LevelSource?) -> Void) {
        queue.async {
            let may = allowed()
            guard DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { stillWanted() } }) else { return }
            let made = may ? make() : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if stillWanted() { then(made) } else if let made { queue.async { made.stop() } }
                }
            }
        }
    }

    /// Asks for the output's sound once more, after it could not be had.
    func retryOutput() {
        guard subscription != nil, reading.outputFailed else { return }
        outputDeviceID = nil
        follow(model.snapshot)
    }

    /// Keep the output tap on the current output and the mic reader on a mic
    /// someone else is recording from; stop either when that no longer holds.
    private func follow(_ snap: AudioSnapshot) {
        var r = reading
        if outputDeviceID != snap.defaultOutputID {
            close(&output, on: outputQueue)
            let id = snap.defaultOutputID, uid = snap.current(.output)?.uid, make = openOutput
            outputDeviceID = id
            (r.outputRunning, r.outputFailed) = (false, false)
            // Readings arrive on the audio thread; hop to main before touching state.
            open(on: outputQueue, { [weak self] in
                make(uid) { l, r, bands, silent in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.took(left: l, right: r, bands: bands, silent: silent) } }
                }
            }, stillWanted: { [weak self] in self?.subscription != nil && self?.outputDeviceID == id && self?.output == nil }) { [weak self] made in
                guard let self else { return }
                self.output = made
                var r = self.reading
                (r.outputRunning, r.outputFailed) = (made != nil, made == nil)
                self.show(r)
            }
        }
        let wanted = Levels.micToMeter(snap)
        if micDeviceID != wanted {
            close(&mic, on: micQueue)
            micDeviceID = wanted
            r.micInUse = wanted != nil
            r.micMetering = false
            r.micHistory = []
            r.micStats = nil
            (r.mic, r.micPeak) = (0, 0)
            micBlocks = []
            sinceMoment = 0
            if let id = wanted { startMic(id, again: true) }
        }
        r.appsKnown = snap.clientsAvailable
        // Silence only counts against permission while some app is playing.
        let playing = snap.clients.contains { $0.isPlaying && $0.isNotable }
        if !playing { silentSince = nil; r.outputBlocked = false }
        show(r)
    }

    private func startMic(_ id: UInt32, again: Bool) {
        open(on: micQueue, allowed: micAllowed, { [weak self, openMic] in
            openMic(id) { blockDB in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.took(micDB: blockDB) } }
            }
        }, stillWanted: { [weak self] in self?.subscription != nil && self?.micDeviceID == id && self?.mic == nil }) { [weak self] made in
            guard let self else { return }
            self.mic = made
            var r = self.reading
            r.micMetering = made != nil
            self.show(r)
            // A mic can refuse while it is changing hands. The snapshot may not change again, so ask once more.
            guard made == nil, again else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.subscription != nil, self.micDeviceID == id, self.mic == nil else { return }
                    self.startMic(id, again: false)
                }
            }
        }
    }

    /// Made-up sound for `--probe-cost`: a steady 20 readings a second from the
    /// output and the mic, taken the same way as real ones. Opens nothing.
    func rehearse() {
        (reading.micMetering, reading.outputRunning) = (true, true)
        var n = 0.0
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                n += 1
                let beat = Float(0.55 + 0.3 * sin(n / 3) * cos(n / 7))
                let bands = (0..<Levels.bandCount).map { Float(0.45 + 0.4 * sin(Double($0) / 5 + n / 4)) }
                self.took(left: beat, right: beat * 0.92, bands: bands, silent: false)
                self.took(micDB: -45 + 25 * Float(sin(n / 9) * sin(n / 23)))
            }
        }
        RunLoop.main.add(t, forMode: .common)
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
        r.bands = zip(bands, r.bands).map { max($0, $1 < 0.01 ? 0 : $1 * 0.82) }
        let appsPlaying = model.snapshot.clients.contains { $0.isPlaying && $0.isNotable }
        if silent && appsPlaying {
            silentSince = silentSince ?? now
            r.outputBlocked = now.timeIntervalSince(silentSince!) > 4
        } else {
            silentSince = nil
            r.outputBlocked = false
        }
        show(r)
        if !silent { watchForQuiet() }
    }

    /// Loudness of the last 30 s of 50 ms mic blocks, in dBFS.
    private var micBlocks: [Float] = []
    private var sinceMoment = 0
    private var micPeakAt = Date.distantPast

    private func took(micDB: Float) {
        let now = Date()
        micBlocks.append(micDB)
        let most = Self.moments * Self.blocksPerMoment
        if micBlocks.count > most { micBlocks.removeFirst(micBlocks.count - most) }
        var r = reading
        r.mic = Levels.unit(db: micDB)
        if r.mic >= r.micPeak || now.timeIntervalSince(micPeakAt) > 2 { r.micPeak = r.mic; micPeakAt = now }
        // One point is the loudest block in a third of a second. A point is added
        // when it is whole and never changed after, so the strip moves and does not shimmer.
        sinceMoment += 1
        if sinceMoment == Self.blocksPerMoment {
            sinceMoment = 0
            r.micHistory.append(micBlocks.suffix(Self.blocksPerMoment).max() ?? -120)
            if r.micHistory.count > Self.moments { r.micHistory.removeFirst() }
            r.micStats = Levels.micStats(blockDBs: micBlocks)
        }
        show(r)
    }
}

/// Something that delivers loudness until it is stopped.
protocol LevelSource: AnyObject, Sendable { func stop() }
typealias OutputSink = @Sendable (_ left: Float, _ right: Float, _ bands: [Float], _ silent: Bool) -> Void

// MARK: - Output tap

/// A private system-audio tap and the hidden aggregate device that delivers it.
/// Callbacks arrive on a background queue, about 20 times a second.
private final class OutputTap: LevelSource, @unchecked Sendable {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "audio-doctor.levels.output", qos: .userInitiated)
    private let analyzer: SpectrumAnalyzer

    private init(sampleRate: Double) {
        analyzer = SpectrumAnalyzer(sampleRate: sampleRate)
    }

    static func start(outputUID: String?, sink: @escaping OutputSink) -> OutputTap? {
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
private final class MicReader: LevelSource, @unchecked Sendable {
    let deviceID: UInt32
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "audio-doctor.levels.mic", qos: .userInitiated)
    private var sum: Float = 0, count = 0

    private init(deviceID: UInt32) { self.deviceID = deviceID }

    /// Whether macOS lets the app use a mic. Waits for the answer when it has to ask.
    static func allowed() -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            let answered = DispatchSemaphore(value: 0)
            AVCaptureDevice.requestAccess(for: .audio) { _ in answered.signal() }
            answered.wait()
        }
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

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
