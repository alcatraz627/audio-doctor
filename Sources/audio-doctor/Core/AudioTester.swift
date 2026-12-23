import AVFoundation
import Foundation

/// Hands-on checks for the current route: a chime in the left ear then the
/// right (which also proves the output is really stereo), a live mic meter,
/// and a short echo test that records you and plays it back.
///
/// Everything uses the system default devices, so the test hears exactly
/// what your calls would. Testing a Bluetooth headset's own mic will put it
/// in call mode while the test runs; that is the headset, not the test.
@MainActor
final class AudioTester: ObservableObject {
    enum Mode: Equatable { case idle, tone(Channel), meter, recording, playing }
    enum Channel: String { case left = "Left", right = "Right", both = "Both" }

    /// A failed test, with where to go to fix it.
    struct Problem: Equatable {
        let message: String
        var link: SystemLink?
    }

    @Published private(set) var mode: Mode = .idle
    /// Mic loudness, 0...1, smoothed for display.
    @Published private(set) var level: Float = 0
    @Published private(set) var peak: Float = 0
    @Published private(set) var problem: Problem?
    /// True right after the left/right check, until the person answers.
    @Published private(set) var askStereo = false
    /// The person said the left/right check didn't sound right.
    @Published private(set) var stereoFailed = false
    /// Names the devices the running test actually opened.
    @Published private(set) var testedDevice: String?
    /// A mic test is waiting for the person to answer the microphone permission dialog.
    @Published private(set) var waitingForMic: MicRequest?
    /// When the running step of a test ends, for the countdown.
    @Published private(set) var phaseEnds: Date?
    /// A plain line about a test that ended by itself, such as the level test timing out.
    @Published private(set) var notice: String?

    /// The Left to Right check is running, so the chip for it can say so.
    @Published private(set) var checkingStereo = false

    enum MicRequest { case meter, echo }

    /// Told when a test starts and stops, so the healer can hold still meanwhile.
    var onActiveChange: ((Bool) -> Void)?

    private var engine: AVAudioEngine?
    private var tapped = false
    private var recorded: [AVAudioPCMBuffer] = []
    private var stopWork: DispatchWorkItem?
    private var problemWork: DispatchWorkItem?
    private var noticeWork: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?
    private var heardSignal = false
    private var heldLevel: Float = 0, heldPeak: Float = 0, shownAt = Date.distantPast

    static let echoSeconds: Double = 4
    /// The level test stops itself after this long.
    static let meterSeconds: Double = 20

    var isBusy: Bool { mode != .idle }

    /// False in a rehearsal, where a click must not record or play anything.
    private let live: Bool

    init(live: Bool = true) { self.live = live }

    private func mayRun() -> Bool {
        if !live { say("No sound in a rehearsal") }
        return live
    }

    // MARK: Output

    /// Play a short low chime in the left ear, then a high one in the right.
    func stereoCheck() {
        guard mayRun() else { return }
        askStereo = false
        stereoFailed = false
        checkingStereo = true
        playTone(.left) { [weak self] in
            self?.playTone(.right) { [weak self] in
                self?.finish()
                self?.askStereo = true
            }
        }
    }

    func answerStereo(heardCorrectly: Bool) {
        askStereo = false
        stereoFailed = !heardCorrectly
    }

    func playTone(_ channel: Channel, then next: (@MainActor () -> Void)? = nil) {
        guard mayRun() else { return }
        teardown()
        problem = nil
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            fail(Problem(message: "There's no output device to play on.", link: .sound))
            return
        }
        let duration = 0.9
        var frame = 0
        let total = Int(duration * rate)
        // A soft plucked note: G4 on the left, C5 on the right. Upper overtones
        // die away faster than the fundamental, which is what makes it warm
        // instead of a beep.
        let freq = channel == .right ? 523.25 : 392.0
        let source = AVAudioSourceNode(format: format) { _, _, count, list -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(list)
            for i in 0..<Int(count) {
                let t = Double(frame) / rate
                let attack = min(1, t / 0.006)
                let tail = min(1, max(0, (duration - t) / 0.08))
                let w = 2 * Double.pi * freq * t
                let tone = sin(w) * exp(-t / 0.32)
                    + 0.35 * sin(2 * w) * exp(-t / 0.14)
                    + 0.12 * sin(3 * w) * exp(-t / 0.07)
                let v = frame < total ? Float(tone * 0.2 * attack * tail) : 0
                let l: Float = channel == .right ? 0 : v
                let r: Float = channel == .left ? 0 : v
                if bufs.count >= 2 {
                    bufs[0].mData!.assumingMemoryBound(to: Float.self)[i] = l
                    bufs[1].mData!.assumingMemoryBound(to: Float.self)[i] = r
                }
                frame += 1
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch {
            fail(Problem(message: "Couldn't start the speakers: \(error.localizedDescription)", link: .sound))
            return
        }
        begin(engine, mode: .tone(channel))
        schedule(after: duration + 0.15) { [weak self] in
            self?.teardown()
            if let next { next() } else { self?.finish() }
        }
    }

    // MARK: Input

    /// Show the mic level live until stopped (or 20 s, whichever is first).
    func startMeter() {
        withMicAccess(.meter) { [weak self] in
            guard let self, self.startInput(record: false) else { return }
            self.mode = .meter
            self.schedule(after: Self.meterSeconds) { [weak self] in
                self?.finish()
                self?.say("Level test ended after \(Int(Self.meterSeconds)) seconds")
            }
            self.watchForSilence()
        }
    }

    /// Record a few seconds, then play them back through the output.
    func echoTest() {
        withMicAccess(.echo) { [weak self] in
            guard let self, self.startInput(record: true) else { return }
            self.mode = .recording
            self.schedule(after: Self.echoSeconds) { [weak self] in self?.playBack() }
            self.watchForSilence()
        }
    }

    func stop() { finish() }

    /// Check microphone permission first, asking once if it was never asked,
    /// so a refusal reads as "not allowed" and not as a dead mic.
    private func withMicAccess(_ request: MicRequest, _ run: @escaping @MainActor () -> Void) {
        guard mayRun() else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            run()
        case .notDetermined:
            waitingForMic = request
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor [weak self] in
                    self?.waitingForMic = nil
                    if granted { run() } else { self?.denyMic() }
                }
            }
        default:
            denyMic()
        }
    }

    private func denyMic() {
        fail(Problem(message: "Audio Doctor isn't allowed to use the microphone.", link: .micPrivacy))
    }

    private func startInput(record: Bool) -> Bool {
        teardown()
        problem = nil
        notice = nil
        recorded = []
        heardSignal = false
        (heldLevel, heldPeak) = (0, 0)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail(Problem(message: "No mic is available to test.", link: .sound))
            return false
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let rms = Self.rms(buffer)
            let copy = record ? Self.copy(buffer) : nil
            Task { @MainActor in
                guard let self else { return }
                // Fast attack, slow release, so the meter reads like a real one.
                self.heldLevel = rms > self.heldLevel ? rms : self.heldLevel * 0.85 + rms * 0.15
                self.heldPeak = max(self.heldPeak * 0.995, rms)
                // The mic answers up to a hundred times a second; the screen needs twenty.
                let now = Date()
                if now.timeIntervalSince(self.shownAt) >= 0.05 {
                    self.shownAt = now
                    (self.level, self.peak) = (self.heldLevel, self.heldPeak)
                }
                if rms > 0.02 { self.heardSignal = true }
                if let copy { self.recorded.append(copy) }
            }
        }
        tapped = true
        self.engine = engine
        do { try engine.start() } catch {
            fail(Problem(message: "Couldn't open the mic: \(error.localizedDescription)", link: .micPrivacy))
            return false
        }
        begin(engine, mode: .meter)
        return true
    }

    /// Exactly zero for two seconds means blocked or muted, not "quiet room".
    private func watchForSilence() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mode == .meter || self.mode == .recording, !self.heardSignal, self.heldPeak < 0.001 else { return }
                self.problem = Problem(message: "No signal at all from the mic. It may be muted, set to zero input volume, or blocked.",
                                       link: .sound)
            }
        }
    }

    private func playBack() {
        let buffers = recorded
        teardown()
        guard let first = buffers.first else {
            fail(Problem(message: "Nothing was recorded. Try the level test to see if the mic hears you.", link: .micPrivacy))
            return
        }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: first.format)
        do { try engine.start() } catch {
            fail(Problem(message: "Couldn't play the recording back: \(error.localizedDescription)", link: .sound))
            return
        }
        for b in buffers { player.scheduleBuffer(b) }
        recorded = []   // the player holds them now, and lets go when it is done
        player.play()
        begin(engine, mode: .playing)
        let seconds = buffers.reduce(0.0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
        schedule(after: seconds + 0.3) { [weak self] in self?.finish() }
    }

    // MARK: Plumbing

    /// Remember the engine, announce the test, and stop cleanly if the
    /// devices change underneath it (a headset connecting, say).
    private func begin(_ engine: AVAudioEngine, mode: Mode) {
        self.engine = engine
        self.mode = mode
        onActiveChange?(true)
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fail(Problem(message: "The audio device changed during the test. Run it again."))
            }
        }
    }

    private func schedule(after seconds: Double, _ work: @escaping @MainActor () -> Void) {
        stopWork?.cancel()
        phaseEnds = Date().addingTimeInterval(seconds)
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        stopWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finish() {
        stopWork?.cancel()
        stopWork = nil
        teardown()
        mode = .idle
        level = 0
        peak = 0
        phaseEnds = nil
        checkingStereo = false
        onActiveChange?(false)
    }

    /// Say something short about a test that ended on its own, then clear it.
    private func say(_ text: String) {
        notice = text
        noticeWork?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.notice = nil } }
        noticeWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
    }

    private func teardown() {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        configObserver = nil
        if let engine {
            // Touching inputNode on an output-only engine creates one and can
            // trigger a mic permission prompt, so only untap when we tapped.
            if tapped { engine.inputNode.removeTap(onBus: 0) }
            engine.stop()
        }
        engine = nil
        tapped = false
    }

    /// Show a problem, then clear it after a while so it never goes stale.
    private func fail(_ p: Problem) {
        stopWork?.cancel()
        teardown()
        mode = .idle
        level = 0
        peak = 0
        phaseEnds = nil
        checkingStereo = false
        onActiveChange?(false)
        problem = p
        problemWork?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.problem = nil } }
        problemWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: item)
    }

    func dismissProblem() { problem = nil }

    /// For `--capture` renders only: show a test in a state that is hard to hold still for a screenshot.
    func poseForCapture(mode: Mode = .idle, waitingForMic: MicRequest? = nil, secondsLeft: Double? = nil,
                        checkingStereo: Bool = false, notice: String? = nil) {
        self.mode = mode
        self.waitingForMic = waitingForMic
        phaseEnds = secondsLeft.map { Date().addingTimeInterval($0) }
        self.checkingStereo = checkingStereo
        self.notice = notice
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[0][i] * data[0][i] }
        guard sum > 0 else { return 0 }
        // Map roughly -50 dB...0 dB onto 0...1 so speech lands mid-scale.
        let db = 20 * log10(max(sqrtf(sum / Float(n)), 1e-6))
        return max(0, min(1, (db + 50) / 50))
    }

    nonisolated private static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        c.frameLength = b.frameLength
        if let src = b.floatChannelData, let dst = c.floatChannelData {
            for ch in 0..<Int(b.format.channelCount) {
                dst[ch].update(from: src[ch], count: Int(b.frameLength))
            }
        }
        return c
    }
}
