import ClaudeMacKit
import Foundation
import SwiftUI

/// `audio-doctor --self-test`: checks the routing rules against invented
/// devices. Stands in for XCTest, which needs full Xcode.
enum SelfTest {
    nonisolated(unsafe) private static var failures = 0
    nonisolated(unsafe) private static var passes = 0

    private static func check(_ ok: Bool, _ what: String) {
        if ok { passes += 1 } else { failures += 1; print("FAIL: \(what)") }
    }

    // A small cast of devices modelled on the real desk setup.
    static let boseOut = dev(1, "68-F2-1F-0F-66-0E:output", "Big Bose", .output, .bluetooth, ch: 2, rate: 48_000)
    static let boseOutCall = dev(1, "68-F2-1F-0F-66-0E:output", "Big Bose", .output, .bluetooth, ch: 1, rate: 16_000)
    static let boseMic = dev(2, "68-F2-1F-0F-66-0E:input", "Big Bose", .input, .bluetooth, ch: 1, rate: 16_000)
    static let onePlus = dev(3, "40-72-18-CA-FE-FB:output", "OnePlus Buds Pro 3", .output, .bluetooth, ch: 2, rate: 48_000)
    static let jblGo = dev(4, "18-90-67-08-30-7F:output", "JBL Go 3", .output, .bluetooth, ch: 2, rate: 44_100)
    static let mbpOut = dev(5, "BuiltInSpeakerDevice", "MacBook Pro Speakers", .output, .builtIn, ch: 2, rate: 48_000)
    static let mbpMic = dev(6, "BuiltInMicrophoneDevice", "MacBook Pro Microphone", .input, .builtIn, ch: 1, rate: 48_000)
    static let lg = dev(7, "1E6DA277-0000", "LG ULTRAWIDE", .output, .hdmi, ch: 2, rate: 48_000)
    static let brio = dev(8, "AppleUSBAudioEngine:Brio 100:3", "Brio 100", .input, .usb, ch: 1, rate: 48_000)

    static func dev(_ id: UInt32, _ uid: String, _ name: String, _ d: Direction, _ t: Transport,
                    ch: Int, rate: Double, running: Bool = false, canDefault: Bool = true) -> DeviceInfo {
        DeviceInfo(objectID: id, uid: uid, name: name, direction: d, transport: t,
                   channels: ch, sampleRate: rate, isRunning: running, canBeDefault: canDefault)
    }

    /// Defaults, but with the headset mic listed first, to prove the stereo rule demotes it.
    static func micFirstOn() -> DoctorSettings {
        var m = DoctorSettings.defaults
        m.inputOrder = [DeviceRef(name: "Big Bose"), DeviceRef(name: "MacBook Pro Microphone")]
        return m
    }

    /// macOS can hold the opening of a sound tap for as long as its permission
    /// question is on screen. The panel opens anyway, and a tap that arrives
    /// after the panel has closed is stopped.
    @MainActor private static func slowSoundNeverHoldsTheApp() {
        final class Slow: LevelSource, @unchecked Sendable { var stopped = false; func stop() { stopped = true } }
        let tap = Slow(), levels = LevelMonitor(model: DoctorModel(observeOnly: true))
        levels.openOutput = { _, _ in Thread.sleep(forTimeInterval: 0.4); return tap }
        let from = Date()
        levels.start()
        check(Date().timeIntervalSince(from) < 0.3, "opening the panel does not wait for the sound tap")
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        check(levels.reading.outputRunning && !tap.stopped, "the tap is used once it is there")
        levels.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        tap.stopped = false
        levels.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        levels.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        check(tap.stopped && !levels.reading.outputRunning, "a tap that comes too late is stopped")
    }

    /// The panel closes while macOS still waits for an answer about the microphone:
    /// the sound tap stops at once, and the answer opens no microphone.
    @MainActor private static func closingThePanelEndsTheMeters() {
        final class Fake: LevelSource, @unchecked Sendable { var opened = false, stopped = false; func stop() { stopped = true } }
        let tap = Fake(), mic = Fake(), model = DoctorModel(observeOnly: true)
        model.poseForCapture(.call)
        let levels = LevelMonitor(model: model)
        levels.openOutput = { _, _ in tap }
        levels.micAllowed = { Thread.sleep(forTimeInterval: 0.8); return true }
        levels.openMic = { _, _ in mic.opened = true; return mic }
        levels.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(LevelsCard.Spot.mic.words(levels.reading, cut: nil) == "mic in use, no level", "a mic in use that can't be read is not called unused")
        levels.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(tap.stopped, "the sound tap stops while the microphone question is still open")
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        check(!mic.opened, "a microphone allowed after the panel closed is not opened")
        levels.start()
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        check(mic.opened && levels.reading.micMetering, "a microphone allowed while the panel is open is metered")
        levels.stop()
    }

    /// The same call mode, as a call and left over: in the finding, the route, the timeline.
    @MainActor private static func aCallIsAmberAndAStuckHeadsetRed() {
        for (scene, state, level) in [(DoctorModel.Scene.call, AudioSnapshot.CallState.call, Severity.warn), (.stuck, .stuck, .bad)] {
            let s = scene.snapshot, found = Diagnosis.findings(s, settings: scene.settings, state: DoctorState()).first { $0.id == "callmode" }
            check(s.callState(boseOutCall) == state && found?.severity == level, "call mode is \(state) in the diagnosis")
            let g = GraphLayout(s, settings: scene.settings, compact: true), edges = g.placed(in: CGSize(width: 300, height: 80)).edges
            check(g.speakers.first?.call == state && !edges.isEmpty && edges.allSatisfy { $0.kind == (state == .stuck ? .stuck : .call) }, "and in the route")
            let bar = TimelineLane.build(scene.history, scale: TimeScale(end: Date(), minutes: 10), most: 0)[0].bars.last
            check(bar?.striped == true && bar?.color == state.color, "and in the timeline")
        }
        check(DoctorModel.Scene.call.snapshot.callState(boseMic) == .call && DoctorModel.Scene.stuck.snapshot.callState(boseMic) == nil, "a headset mic nothing records from is in no call")
        var unread = DoctorModel.Scene.stuck.snapshot
        unread.clientsAvailable = false
        check(unread.callState(boseOutCall) == .call, "a headset is not called stuck when the apps can't be seen")
    }

    /// An app can record from another mic than the Mac's own.
    @MainActor private static func eachAppIsNamedWithTheMicItUses() {
        let before = AudioSnapshot(devices: [boseOut, boseMic, mbpMic], defaultOutputID: 1, defaultInputID: 6)
        var after = before
        after.clients = [ClientInfo(pid: 7, bundleID: nil, name: "Chrome", outputDeviceIDs: [], inputDeviceIDs: [2], isPlaying: false, isRecording: true)]
        check(DoctorModel.appChanges(from: before, to: after) == [.startedRecording("Chrome", from: "Big Bose")], "the log names the mic an app opened, not the Mac's own")
        let now = Date(), scale = TimeScale(end: now, minutes: 10)
        let mic = TimelineLane.build([HistorySample(after, at: now.addingTimeInterval(-60))], scale: scale, most: 0)[1].bars
        check(mic.map(\.name) == ["Big Bose"] && mic.allSatisfy(\.striped), "and so does the timeline")
        after.clients = [ClientInfo(pid: 7, bundleID: nil, name: "Chrome", outputDeviceIDs: [1], inputDeviceIDs: [6], isPlaying: true, isRecording: true)]
        let both = TimelineLane.build([HistorySample(after, at: now.addingTimeInterval(-60))], scale: scale, most: 5)
        check(both[1].bars.allSatisfy { !$0.striped } && both[2].bars.map(\.name) == ["recording and playing"], "playing while recording is not called a call")
    }

    /// macOS failing to list the apps is told apart from no app using sound.
    @MainActor private static func anUnreadableListIsNotNobody() {
        check(AudioSystem.processes(of: 0xFFFF_FFF0) == nil, "a list that can't be read is not an empty one")
        let known = DoctorModel.Scene.music.snapshot, unread = DoctorModel.Scene.unread.snapshot
        check(DoctorModel.appChanges(from: known, to: unread).isEmpty && DoctorModel.appChanges(from: unread, to: known).isEmpty,
              "a read that saw no apps says nothing about them starting or stopping")
        let g = GraphLayout(unread, settings: .defaults, compact: false)
        check(g.middle.first?.subtitle == "unavailable" && g.words(for: "spk-\(boseOut.id)")?.hasSuffix("unavailable") == true, "the route says it can't tell, not idle or silent")
        let now = Date(), then = [HistorySample(unread, at: now.addingTimeInterval(-60))]
        check(ActivityTimeline.describe(at: now, in: then, scale: TimeScale(end: now, minutes: 10)).hasSuffix("unavailable"), "and so does the timeline")
        check(Diagnosis.headline(Diagnosis.findings(unread, settings: .defaults, state: DoctorState())) == Diagnosis.appsUnknown, "and the headline is not Healthy")
    }

    /// An output meter that could not be opened says so, and Retry asks again.
    @MainActor private static func aMeterThatFailedIsNotLive() {
        final class Fake: LevelSource, @unchecked Sendable { func stop() {} }
        final class Tries: @unchecked Sendable { var n = 0 }
        let tries = Tries(), model = DoctorModel(observeOnly: true)
        model.poseForCapture(.music)
        let levels = LevelMonitor(model: model)
        levels.openOutput = { _, _ in tries.n += 1; return tries.n == 1 ? nil : Fake() }
        levels.start()
        check(levels.facts.output == .starting, "a meter still being opened is not live")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(levels.facts.output == .unavailable && LevelsCard.Spot.left.words(levels.reading, cut: nil) == "left not measured", "a meter that failed is unavailable, not silent")
        levels.retryOutput()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(levels.facts.output == .live && tries.n == 2, "Retry opens it again")
        levels.stop()
    }

    /// A button is there only for something that can be done, and says what.
    @MainActor private static func aFixNamesWhatItWillDo() {
        var call = DoctorModel.Scene.call.snapshot
        func fixes(_ s: AudioSnapshot, _ id: String) -> [FixAction]? { Diagnosis.findings(s, settings: .defaults, state: DoctorState()).first { $0.id == id }?.actions }
        check(fixes(call, "callmode") == [.use(mbpMic)], "the button names the mic it will switch to")
        call.devices.removeAll { $0.id == mbpMic.id }
        check(fixes(call, "callmode") == [.openLink(.sound)], "with only a hidden mic left, no switch is offered")
        let none = Diagnosis.findings(AudioSnapshot(), settings: .defaults, state: DoctorState())
        check(none.map(\.id) == ["nodevices"] && none[0].actions == [.openLink(.sound)], "with nothing connected there is one finding and one button")
        let unpicked = AudioSnapshot(devices: [mbpOut, mbpMic])
        check(fixes(unpicked, "noout") == [.use(mbpOut)] && fixes(unpicked, "nomic") == [.use(mbpMic)], "a device that is here and not picked is one press away")
    }

    /// The mic strip draws nothing under -60 dB, and still says what was measured.
    @MainActor private static func aQuietRoomIsComparedAsMeasured() {
        var r = LevelMonitor.Reading()
        r.micHistory = [-70, -50]
        r.micStats = Levels.MicStats(floorDB: -70, loudDB: -50)
        let first = LevelMonitor.moments - 2
        check(LevelsCard.Spot.moment(first).words(r, cut: nil).hasSuffix("· noise floor"), "a moment as quiet as the noise floor is the noise floor")
    }

    /// A widget stays on the desktop as it was drawn while devices come and go.
    @MainActor private static func aWidgetButtonDoesWhatItSays() {
        func state(next: String?) -> SoundState {
            SoundState(word: "Sound is well", level: 0, healing: true, output: .init(name: "Big Bose", symbol: "headphones", why: "", next: next))
        }
        let drawn = state(next: "USB headset"), now = state(next: "MacBook Pro Speakers")
        check(!now.offers(as: drawn, \.output) && now.offers(as: now, \.output), "a button moves sound only to the device it names")
        check(!now.offers(as: nil, \.output) && !state(next: nil).offers(as: state(next: nil), \.output), "with no device named, nothing moves")
        check(now.headline != drawn.headline, "another next device draws the widget again")
    }

    /// A second launch reaches the copy that runs, with what it asked for, and never a copy that only watches.
    @MainActor private static func aSecondLaunchIsHeardOnce() {
        let id = "audio-doctor-selftest-\(getpid())", folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defer { try? FileManager.default.removeItem(at: folder) }
        var heard: [String] = []
        Handoff.listen([], id: id, show: { heard.append("show") }, openSettings: { heard.append("settings") })
        Handoff.listen(["--observe"], id: id, show: { heard.append("watcher") }, openSettings: { heard.append("watcher") })
        check(Handoff.claim([], in: folder, id: id) && Handoff.claim(["--observe"], in: folder, id: id), "the first copy goes on, and one that only watches")
        check(!Handoff.claim(["--open-settings"], in: folder, id: id), "a second copy does not go on")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        check(heard == ["show", "settings"], "a second launch for Settings opens Settings, in the running copy alone: \(heard)")
    }

    /// The panel at the largest text size, in a call, on a screen too short for it.
    @MainActor private static func thePanelFitsTheScreen() {
        TextSize.factor = 1.4
        defer { TextSize.factor = 1 }
        let model = DoctorModel(observeOnly: true)
        model.poseForCapture(.call)
        func height(_ room: CGFloat?) -> CGFloat {
            let host = NSHostingController(rootView: MenuView(model: model, tester: AudioTester(live: false), levels: LevelMonitor(model: model, fixed: .sample),
                                                              room: room, openDoctor: {}))
            host.sizingOptions = [.preferredContentSize]
            host.view.layoutSubtreeIfNeeded()
            return host.preferredContentSize.height
        }
        let whole = height(nil)
        check(whole > 680 && height(680) == 680, "the panel is never taller than its screen: \(whole), \(height(680))")
        check(height(3_000) == whole, "with room to spare the panel is as tall as what is in it")
    }

    static func rehearsalLeavesNothingBehind() {
        MainActor.assumeIsolated {
            let tester = AudioTester(live: false)
            tester.echoTest()
            tester.startMeter()
            tester.stereoCheck()
            check(tester.mode == .idle && tester.waitingForMic == nil && !tester.checkingStereo && tester.notice != nil, "a rehearsal records and plays nothing")
            let domain = "audio-doctor-selftest", own = UserDefaults(suiteName: domain)!, typed = own.volatileDomain(forName: UserDefaults.argumentDomain)
            defer { own.removePersistentDomain(forName: domain) }
            own.set("login", forKey: "settings.search")
            own.setVolatileDomain(["textSize": "largest"], forName: UserDefaults.argumentDomain)
            let putBack = OwnChoices.hold(in: own, domain: domain)
            own.set("headset", forKey: "settings.search")
            own.set(true, forKey: DockPresence.switcherKey)
            putBack()
            own.setVolatileDomain(typed, forName: UserDefaults.argumentDomain)
            check(own.object(forKey: "textSize") == nil, "a text size asked for on the command line is not saved")
            check(own.string(forKey: "settings.search") == "login" && own.object(forKey: DockPresence.switcherKey) == nil,
                  "a rehearsal puts back the search and the Dock choice")
        }
    }

    static func run() -> Bool {
        let s = DoctorSettings.defaults
        let now = Date()
        let longAgo: [String: Date] = [:]

        func decide(_ d: Direction, _ devices: [DeviceInfo], current: DeviceInfo?, settings: DoctorSettings = s,
                    override: DeviceRef? = nil, seen: [String: Date] = longAgo) -> HealDecision {
            let activeOut = devices.first { $0.direction == .output && $0.objectID == current?.objectID }
                ?? Healer.candidates(.output, devices: devices, settings: settings, activeOutput: nil).first
            return Healer.decide(d, devices: devices, current: current, settings: settings, override: override,
                                 activeOutput: d == .input ? activeOut : nil, firstSeen: seen, now: now)
        }

        // Preference order
        check(decide(.output, [mbpOut, boseOut, lg], current: mbpOut) == .switchTo(boseOut, "top of your output list"),
              "Bose beats MacBook speakers")
        check(decide(.output, [mbpOut, jblGo, lg], current: mbpOut) == .switchTo(jblGo, "top of your output list"),
              "without Bose or OnePlus, JBL Go wins")
        check(decide(.output, [boseOut, onePlus, mbpOut], current: boseOut) == .keep("already on Big Bose"),
              "OnePlus connecting does not steal from Bose")
        check(decide(.output, [boseOut, onePlus, mbpOut], current: onePlus) == .switchTo(boseOut, "top of your output list"),
              "macOS auto-switch to OnePlus is undone")

        // Hidden and unlisted devices
        check(decide(.output, [lg], current: lg) == .keep("nothing on your list is connected"),
              "only a hidden device: leave it, don't churn")
        var hideBose = s
        hideBose.hidden.append(DeviceRef(name: "Big Bose"))
        check(decide(.output, [boseOut, mbpOut], current: mbpOut, settings: hideBose) == .keep("already on MacBook Pro Speakers"),
              "a hidden device is never chosen even when listed")
        check(Healer.candidates(.input, devices: [brio, mbpMic], settings: s, activeOutput: nil) == [mbpMic],
              "hidden webcam mic is not a candidate")

        // Settling: a device that just appeared waits before being chosen
        let fresh = [boseOut.id: now.addingTimeInterval(-0.5)]
        if case .wait(let until) = decide(.output, [boseOut, mbpOut], current: mbpOut, seen: fresh) {
            check(abs(until.timeIntervalSince(now) - 1.0) < 0.001, "settle wait ends 1.5 s after first seen")
        } else {
            check(false, "freshly connected Bose waits to settle")
        }
        let settled = [boseOut.id: now.addingTimeInterval(-2)]
        check(decide(.output, [boseOut, mbpOut], current: mbpOut, seen: settled) == .switchTo(boseOut, "top of your output list"),
              "settled Bose is chosen")

        // Call-mode avoidance on input
        var micFirst = s
        micFirst.inputOrder = [DeviceRef(name: "Big Bose"), DeviceRef(name: "MacBook Pro Microphone")]
        check(Healer.candidates(.input, devices: [boseMic, mbpMic], settings: micFirst, activeOutput: boseOut) == [mbpMic, boseMic],
              "Bose mic drops behind MacBook mic while Bose plays")
        check(Healer.candidates(.input, devices: [boseMic], settings: micFirst, activeOutput: boseOut) == [boseMic],
              "Bose mic is still used when it is the only mic")
        check(Healer.candidates(.input, devices: [boseMic, mbpMic], settings: micFirst, activeOutput: mbpOut) == [boseMic, mbpMic],
              "no reordering when output is not Bluetooth")
        micFirst.avoidCallMode = false
        check(Healer.candidates(.input, devices: [boseMic, mbpMic], settings: micFirst, activeOutput: boseOut) == [boseMic, mbpMic],
              "avoidance off: list order is respected")

        // Manual overrides
        let jblPin = DeviceRef(name: "JBL Go 3")
        check(decide(.output, [boseOut, jblGo], current: boseOut, override: jblPin) == .switchTo(jblGo, "manual pick"),
              "an override beats the list")
        check(decide(.output, [boseOut, mbpOut], current: mbpOut, override: jblPin) == .switchTo(boseOut, "top of your output list"),
              "an override for a missing device falls back to the list")

        // Who changed it
        check(Healer.classify(newDefaultID: 1, newDeviceFirstSeen: .distantPast, previousDefaultStillPresent: true,
                              lastSetByUs: (1, now.addingTimeInterval(-1)), now: now) == .ours,
              "our own change is recognised")
        check(Healer.classify(newDefaultID: 3, newDeviceFirstSeen: now.addingTimeInterval(-0.5), previousDefaultStillPresent: true,
                              lastSetByUs: (1, now.addingTimeInterval(-1)), now: now) == .automatic,
              "a jump to a device that just connected is macOS")
        check(Healer.classify(newDefaultID: 3, newDeviceFirstSeen: now.addingTimeInterval(-8), previousDefaultStillPresent: true,
                              lastSetByUs: nil, now: now) == .automatic,
              "a late jump to a just-connected OnePlus is still macOS, not a pick")
        check(Healer.classify(newDefaultID: 5, newDeviceFirstSeen: .distantPast, previousDefaultStillPresent: false,
                              lastSetByUs: nil, now: now) == .automatic,
              "falling back because the old device left is macOS")
        check(Healer.classify(newDefaultID: 4, newDeviceFirstSeen: .distantPast, previousDefaultStillPresent: true,
                              lastSetByUs: nil, now: now) == .manual,
              "picking a device that was already there is a person, even right after another device connects")

        // Stepping down and up
        let ranked = [boseOut, jblGo, mbpOut]
        check(Healer.step(down: true, ranked: ranked, current: boseOut) == .override(jblGo), "step down from Bose to JBL")
        check(Healer.step(down: true, ranked: ranked, current: mbpOut) == .none, "nothing below the bottom")
        check(Healer.step(down: false, ranked: ranked, current: jblGo) == .auto, "stepping up to the top returns to auto")
        check(Healer.step(down: false, ranked: ranked, current: mbpOut) == .override(jblGo), "step up from MacBook to JBL")
        check(Healer.step(down: false, ranked: ranked, current: boseOut) == .none, "nothing above the top")

        // Anti-thrash governor
        var g = Governor()
        for i in 0..<3 { check(!g.record(.output, now: now.addingTimeInterval(Double(i))), "correction \(i + 1) does not pause") }
        check(g.record(.output, now: now.addingTimeInterval(3)), "the 4th correction in 20 s pauses")
        check(g.isPaused(.output, now: now.addingTimeInterval(10)), "paused shortly after tripping")
        check(!g.isPaused(.output, now: now.addingTimeInterval(70)), "pause expires")
        check(!g.isPaused(.input, now: now.addingTimeInterval(10)), "pausing output leaves input alone")
        var g2 = Governor()
        for i in 0..<6 { check(!g2.record(.output, now: now.addingTimeInterval(Double(i) * 25)), "spread-out corrections never pause (\(i))") }

        // Device facts
        check(boseOut.bluetoothAddress == "68:F2:1F:0F:66:0E", "Bluetooth address parsed from UID")
        check(mbpOut.bluetoothAddress == nil, "built-in device has no Bluetooth address")
        check(boseOutCall.isInCallMode && !boseOut.isInCallMode, "16 kHz Bluetooth output is call mode, 48 kHz is not")
        check(!dev(9, "x", "USB", .output, .usb, ch: 1, rate: 16_000).isInCallMode, "16 kHz USB is not call mode")
        check(boseMic.isSameHardware(as: boseOut) && !mbpMic.isSameHardware(as: boseOut), "headset sides pair up")

        // Hiding: one side of a device that has two
        let holeOut = dev(20, "BlackHole2ch_UID", "BlackHole 2ch", .output, .virtual, ch: 2, rate: 48_000)
        let holeIn = dev(20, "BlackHole2ch_UID", "BlackHole 2ch", .input, .virtual, ch: 2, rate: 48_000)
        var hides = s
        hides.setHidden(holeOut, true, among: [holeOut, holeIn])
        check(hides.isHidden(holeOut) && !hides.isHidden(holeIn), "hiding the output leaves the input of the same device shown")
        let older = #"{"enabled":true,"outputOrder":[],"inputOrder":[],"hidden":[{"name":"BlackHole 2ch"}],"avoidCallMode":true,"autoRestoreStereo":true,"respectManualSwitches":true,"alertsFollowOutput":true}"#
        if var kept = try? JSONDecoder().decode(DoctorSettings.self, from: Data(older.utf8)) {
            check(kept.isHidden(holeOut) && kept.isHidden(holeIn), "an entry saved before sides were told apart still hides both")
            kept.setHidden(holeOut, false, among: [holeOut, holeIn])
            check(!kept.isHidden(holeOut) && kept.isHidden(holeIn), "showing one side of it keeps the other hidden")
        } else {
            check(false, "settings saved by an older version load")
        }

        // Standing: what a row says about itself is what the policy did
        func standing(_ d: DeviceInfo, _ devices: [DeviceInfo], current: DeviceInfo, pin: DeviceRef? = nil) -> String? {
            Healer.standing(d, devices: devices, current: current, settings: micFirstOn(), override: pin, activeOutput: boseOut, healing: true)
        }
        check(standing(boseMic, [boseMic, mbpMic], current: mbpMic) == "Skipped for stereo", "a headset mic passed over for stereo says so")
        check(standing(boseMic, [boseMic], current: boseMic) == "No other listed mic" && standing(boseMic, [boseMic, mbpMic], current: boseMic, pin: DeviceRef(boseMic)) == "Pinned",
              "the mic in use is never called skipped")
        check(Healer.standing(boseMic, devices: [boseMic, mbpMic], current: mbpMic, settings: s, override: nil, activeOutput: boseOut, healing: true) == nil,
              "a mic that is lower on the list anyway was not skipped for stereo")

        // Events: one filter for the rows, the dots and the copy
        var filter = EventFilter()
        filter.press(.warning)
        check(LogEntry.Kind.allCases.filter(filter.shows) == [.warning], "one press leaves one kind")
        filter.press(.warning)
        check(filter.isAll, "the same press again brings all of them back")
        filter.hide(.info)
        check(!filter.shows(.info) && filter.shows(.warning), "one kind can be hidden by itself")

        // The command line
        check(Flags.read(["--help"]) == .help && Flags.read(["--bogus"]) == .wrong("unknown: --bogus"), "help and an unknown flag never start the app")
        check(Flags.read(["--capture"]) == .wrong("--capture needs <dir>") && Flags.read(["--rehearse", "/tmp"]) == .wrong("--rehearse needs <steps>"),
              "a flag without its value never starts the app")
        check(Flags.read([]) == .go && Flags.read(["--auto-quit", "600", "--observe", "-textSize", "large", "--probe-cost", "panel", "30", "--solid"]) == .go,
              "the flags in use are known, and so is a setting given for one run")

        // Diagnosis
        let slack = ClientInfo(pid: 10, bundleID: "com.tinyspeck.slackmacgap", name: "Slack",
                               outputDeviceIDs: [1], inputDeviceIDs: [2], isPlaying: true, isRecording: true)
        var callSnap = AudioSnapshot(devices: [boseOutCall, boseMic, mbpOut, mbpMic],
                                     defaultOutputID: 1, defaultInputID: 2, clients: [slack])
        var f = Diagnosis.findings(callSnap, settings: s, state: DoctorState())
        check(f.first?.id == "callmode" && f.first?.actions.first == .use(mbpMic) && f.first?.detail.contains("Slack") == true,
              "call mode names Slack and offers the mic it would move to")
        check(f.first?.severity == .warn && Diagnosis.headline(f) == "Big Bose is in call mode", "a call on the headset's own mic is amber, and the header names it")
        callSnap.clients = []
        f = Diagnosis.findings(callSnap, settings: s, state: DoctorState())
        check(f.first?.actions.first == .restoreStereo(boseOutCall) && f.first?.severity == .bad, "stuck call mode with no recorder is red and offers reconnect")
        var mutedState = DoctorState()
        mutedState.mutedIDs = [mbpMic.id]
        let quiet = Diagnosis.findings(AudioSnapshot(devices: [mbpOut, mbpMic], defaultOutputID: 5, defaultInputID: 6, clients: []), settings: s, state: mutedState)
        check(Diagnosis.worst(quiet) == .info && quiet.contains { $0.title.hasSuffix("is muted") }, "a muted mic is named and colours nothing")

        // A recorder Audio Doctor can't see must never be treated as "nobody recording".
        let boseMicLive = dev(2, "68-F2-1F-0F-66-0E:input", "Big Bose", .input, .bluetooth, ch: 1, rate: 16_000, running: true)
        var hidden = AudioSnapshot(devices: [boseOutCall, boseMicLive, mbpOut, mbpMic], defaultOutputID: 1, defaultInputID: 6)
        f = Diagnosis.findings(hidden, settings: s, state: DoctorState())
        check(!f.contains { $0.actions.contains(.restoreStereo(boseOutCall)) },
              "headset mic running with no visible app: no reconnect offered")
        check(hidden.anyoneRecording, "a running mic with no visible client counts as recording")
        let zoom = dev(9, "ZoomAudioDevice", "ZoomAudioDevice", .input, .virtual, ch: 1, rate: 48_000, running: true)
        hidden.devices = [boseOutCall, boseMic, mbpOut, mbpMic, zoom]
        f = Diagnosis.findings(hidden, settings: s, state: DoctorState())
        check(!f.contains { $0.actions.contains(.restoreStereo(boseOutCall)) }, "virtual input running: no reconnect offered")
        hidden.devices = [boseOutCall, boseMic, mbpOut, mbpMic]
        hidden.clientsAvailable = false
        f = Diagnosis.findings(hidden, settings: s, state: DoctorState())
        check(!f.contains { $0.actions.contains(.restoreStereo(boseOutCall)) } && f.contains { $0.id == "noclients" },
              "app list unavailable: no reconnect, and it says so")

        // "Healthy" must mean healthy.
        let noOut = AudioSnapshot(devices: [mbpMic], defaultOutputID: 0, defaultInputID: 6)
        f = Diagnosis.findings(noOut, settings: s, state: DoctorState())
        check(f.first?.id == "noout" && !f.contains { $0.id == "ok" }, "no output device is bad, never healthy")
        var restoringState = DoctorState()
        restoringState.restoring = [boseOutCall.id]
        callSnap.clients = []
        f = Diagnosis.findings(callSnap, settings: s, state: restoringState)
        check(f.contains { $0.title.hasPrefix("Reconnecting") && $0.actions.isEmpty }, "while reconnecting, say so and offer nothing")
        restoringState.restoreProgress = [boseOutCall.id: "Try 2 of 3"]
        f = Diagnosis.findings(callSnap, settings: s, state: restoringState)
        check(f.contains { $0.busy && $0.detail.hasPrefix("Try 2 of 3") && !$0.title.contains("…") },
              "a reconnect shows its try number on a busy row, with no ellipsis")
        let okSnap = AudioSnapshot(devices: [boseOut, boseMic, mbpMic], defaultOutputID: 1, defaultInputID: 6)
        f = Diagnosis.findings(okSnap, settings: s, state: DoctorState())
        check(f.map(\.id) == ["ok"], "stereo Bose with MacBook mic is healthy")
        let riskySnap = AudioSnapshot(devices: [boseOut, boseMic, mbpMic], defaultOutputID: 1, defaultInputID: 2)
        f = Diagnosis.findings(riskySnap, settings: s, state: DoctorState())
        check(f.first?.id == "btmic", "Bose mic selected while Bose plays is flagged before it bites")

        // Call mode is an output-only fact; a Bluetooth mic's 16 kHz is normal
        check(!boseMic.isInCallMode, "a Bluetooth mic alone is not 'call mode'")
        check(dev(1, "x", "BT", .output, .bluetooth, ch: 1, rate: 48_000).isInCallMode, "a mono Bluetooth output is call mode")
        check(dev(1, "x", "BT", .output, .bluetooth, ch: 2, rate: 0).formatLabel == "format unknown", "unknown rate says so")

        // Candidates skip devices macOS won't accept
        let stubborn = dev(4, "18-90-67-08-30-7F:output", "JBL Go 3", .output, .bluetooth, ch: 2, rate: 44_100, canDefault: false)
        check(Healer.candidates(.output, devices: [stubborn, mbpOut], settings: s, activeOutput: nil) == [mbpOut],
              "a device that can't be default is skipped")
        check(Healer.candidates(.output, devices: [boseOut, mbpOut], settings: s, activeOutput: nil, blocked: [boseOut.id]) == [mbpOut],
              "a device macOS just refused is skipped for now")

        // Explanations answer "why this device?"
        func explain(_ d: Direction, _ devices: [DeviceInfo], _ cur: DeviceInfo?, settings: DoctorSettings = s,
                     override: DeviceRef? = nil, healing: Bool = true, active: DeviceInfo? = nil) -> String {
            Healer.explain(d, devices: devices, current: cur, settings: settings, override: override,
                           activeOutput: active, healing: healing, paused: false, blocked: [])
        }
        check(explain(.output, [mbpOut], mbpOut).contains("Big Bose isn't connected"), "explains the missing favourite")
        check(explain(.output, [boseOut, mbpOut], mbpOut, settings: hideBose).contains("hidden"), "explains a hidden favourite")
        check(explain(.input, [boseMic, mbpMic], mbpMic, settings: micFirstOn(), active: boseOut).contains("stereo"),
              "explains a skipped headset mic")
        check(explain(.output, [boseOut], boseOut, healing: false).contains("off"), "explains auto-heal off")
        check(explain(.output, [jblGo, boseOut], jblGo, override: jblPin).contains("Pinned"), "explains a pin")
        check(explain(.output, [boseOut], boseOut) == "Automatic: top of your list.", "plain case reads plainly")

        // Matching: twins apart, USB replugs together
        let twinA = DeviceRef(name: "JBL Go 3", uid: "18-90-67-08-30-7F:output")
        let twinB = dev(10, "AA-BB-CC-DD-EE-FF:output", "JBL Go 3", .output, .bluetooth, ch: 2, rate: 44_100)
        check(!twinA.matches(twinB), "a same-model headset with another address is a different device")
        let brioRef = DeviceRef(name: "Brio 100", uid: "AppleUSBAudioEngine:Brio 100:3")
        check(brioRef.matches(dev(8, "AppleUSBAudioEngine:Brio 100:5", "Brio 100", .input, .usb, ch: 1, rate: 48_000)),
              "a USB device on another port still matches by name")

        // Levels: the mic meter only rides on a mic another app already has open
        func client(_ name: String, rec: Bool, ins: [UInt32], me: Bool = false) -> ClientInfo {
            ClientInfo(pid: me ? 1 : 2, bundleID: nil, name: name, outputDeviceIDs: [], inputDeviceIDs: ins,
                       isPlaying: false, isRecording: rec, isSelf: me)
        }
        var meterSnap = AudioSnapshot()
        meterSnap.devices = [boseOut, boseMic, mbpMic]
        meterSnap.defaultOutputID = boseOut.objectID
        meterSnap.defaultInputID = boseMic.objectID
        check(Levels.micToMeter(meterSnap) == nil, "no one recording: the idle Bose mic is never opened")
        meterSnap.clients = [client("Audio Doctor", rec: true, ins: [boseMic.objectID], me: true)]
        check(Levels.micToMeter(meterSnap) == nil, "Audio Doctor's own reading doesn't count as someone using the mic")
        meterSnap.clients = [client("Chrome", rec: true, ins: [mbpMic.objectID])]
        check(Levels.micToMeter(meterSnap) == nil, "an app on another mic doesn't open the default one")
        meterSnap.clients = [client("Chrome", rec: true, ins: [boseMic.objectID])]
        check(Levels.micToMeter(meterSnap) == boseMic.objectID, "a call already using the Bose mic gets metered")

        // Levels: arithmetic and wording
        check(Levels.unit(db: -60) == 0 && Levels.unit(db: 0) == 1 && abs(Levels.unit(db: -30) - 0.5) < 0.001,
              "-60 dB is an empty bar, 0 dB a full one")
        check(Levels.micStats(blockDBs: Array(repeating: -40, count: 59)) == nil, "under 3 s of mic, no verdict yet")
        let blocks = Array(repeating: Float(-70), count: 50) + Array(repeating: Float(-25), count: 50)
        check(Levels.micStats(blockDBs: blocks).map { abs($0.range - 45) < 0.01 } == true,
              "loud and quiet blocks 45 dB apart read as a range of 45 dB")
        check(Levels.cutBand(outputRate: 16_000).map { abs(Levels.bandEdges()[$0] - 8000) < 1500 } == true,
              "a 16 kHz call link cuts the spectrum near 8 kHz")
        check(Levels.cutBand(outputRate: 48_000) == nil, "48 kHz output carries the whole range")
        var flat = [Float](repeating: -120, count: 1024)
        flat[Int(1000.0 / (48_000.0 / 2 / 1024))] = -6
        let bars = Levels.bands(binDBs: flat, sampleRate: 48_000)
        let loudest = bars.firstIndex(of: bars.max()!)!
        check(Levels.bandEdges()[loudest] <= 1000 && Levels.bandEdges()[loudest + 1] >= 950,
              "a 1 kHz tone lights the bar around 1 kHz")
        check(Levels.bandwidth(boseOutCall) == "above 8 kHz unavailable" && Levels.bandwidth(boseOut) == "up to 20 kHz",
              "the spectrum says what the format lets through")
        check(!Levels.summary(mic: nil, micMetering: false, micInUse: true).contains("starts when"),
              "a mic in use without a level is not said to be waiting for an app")
        check(AudioSystem.usable(.nan) == nil && AudioSystem.usable(.infinity) == nil && AudioSystem.usable(1e30) == 1 && AudioSystem.usable(0.4) == 0.4,
              "a volume that is no number is no volume")

        check(Levels.db(unit: Levels.unit(db: -18)) == -18 && Levels.db(unit: Levels.unit(db: -40, floor: -90), floor: -90) == -40,
              "a bar's height reads back as the loudness it was drawn from")
        check((0..<Levels.bandCount).allSatisfy { Levels.bandEdges()[$0] < Levels.bandHz($0) && Levels.bandHz($0) < Levels.bandEdges()[$0 + 1] },
              "each spectrum bar is named by a pitch inside it")

        // A read that found nothing new must not redraw the screens
        var again = meterSnap
        again.takenAt = now
        check(again.sameContent(as: meterSnap), "the same desk read later is the same desk")
        again.clients = []
        check(!again.sameContent(as: meterSnap), "an app going quiet is a change")

        // The route under the pointer
        MainActor.assumeIsolated {
            var desk = AudioSnapshot(devices: [boseOut, mbpMic, brio, mbpOut], defaultOutputID: 1, defaultInputID: 6,
                                     clients: [ClientInfo(pid: 7, bundleID: nil, name: "Zoom", outputDeviceIDs: [1], inputDeviceIDs: [6],
                                                          isPlaying: true, isRecording: true)])
            desk.takenAt = now
            let g = GraphLayout(desk, settings: s, compact: false)
            let through = g.route(through: "spk-\(boseOut.id)")
            check(through?.nodes == ["spk-\(boseOut.id)", "app-7", "mic-\(mbpMic.id)"] && through?.edges.count == 2,
                  "pointing at a speaker lights its app and that app's mic, and nothing else")
            check(g.route(through: "gone") == nil && g.words(for: "gone") == nil, "a box that has left lights nothing")
            check(g.words(for: "app-7") == "MacBook Pro Microphone  →  Zoom  →  Big Bose", "an app's route reads from mic to speaker")
            var meters = desk
            meters.clients = [ClientInfo(pid: 9, bundleID: nil, name: "Sound test", outputDeviceIDs: [1], inputDeviceIDs: [], isPlaying: true, isRecording: true, isSelf: true)]
            let idle = GraphLayout(meters, settings: s, compact: true)
            meters.isTesting = true
            check(idle.middle.map(\.id) == ["hub"] && GraphLayout(meters, settings: s, compact: true).middle.map(\.title) == ["Sound test"],
                  "the app's own meters are not shown as an app using sound, and a sound test is")
            desk.clients = (1...6).map { (i: Int32) -> ClientInfo in
                ClientInfo(pid: i, bundleID: nil, name: "App \(i)", outputDeviceIDs: [1], inputDeviceIDs: [], isPlaying: true, isRecording: false)
            }
            desk.clients.append(ClientInfo(pid: 7, bundleID: nil, name: "App 7", outputDeviceIDs: [], inputDeviceIDs: [8], isPlaying: false, isRecording: true))
            let many = GraphLayout(desk, settings: s, compact: false)
            check(many.words(for: "mic-\(brio.id)") == "Brio 100  →  App 7", "a mic used by an app with no box of its own is not called idle")
            check(many.words(for: "spk-\(boseOut.id)")?.contains("App 6") == true && many.words(for: "mic-\(mbpMic.id)")?.contains("not recording") == true,
                  "a speaker names every app on it, and an idle mic stays idle")

            // The timeline, on good history and on none
            let scale = TimeScale(end: now, minutes: 10)
            check(TimelineLane.build([], scale: scale, most: 5).allSatisfy(\.bars.isEmpty), "no history draws two empty lanes")
            let past = [HistorySample(at: now.addingTimeInterval(-3_600), output: boseOut, input: nil, playing: ["Zoom"], recording: []),
                        HistorySample(at: now.addingTimeInterval(-60), output: boseOutCall, input: boseMic, playing: ["Zoom"], recording: ["Zoom"])]
            let lanes = TimelineLane.build(past, scale: scale, most: 5)
            check(lanes[0].bars.map(\.striped) == [false, true] && lanes[0].bars[0].start == scale.start,
                  "a bar that began before the picture starts at its edge, and call mode is its own bar")
            check(lanes[1].bars.count == 1 && lanes.last?.label == "Zoom", "a missing mic leaves a hole, and an app gets a lane")
            check(scale.x(now.addingTimeInterval(-700), 100) == nil && scale.date(250, 100) == now, "a moment outside the picture has no place on it")
            func said(_ secondsAgo: Double, event: Bool) -> String {
                ActivityTimeline.describe(at: now.addingTimeInterval(-secondsAgo), in: Array(past.suffix(1)), scale: scale, isEvent: event)
            }
            check(said(3_000, event: true).hasSuffix("before this timeline") && !said(90, event: true).contains("wasn't running"),
                  "an event the app saw is never said to be from before it ran")
            check(said(90, event: false).hasSuffix("wasn't running") && said(30, event: true).contains("call mode"), "a moment with a reading is told by it")
            check(ActivityTimeline.color(for: "Big Bose") != ActivityTimeline.color(for: "MacBook Pro Speakers"), "two devices get two colours")
        }

        // Learning UIDs and following renames
        var learner = s
        _ = learner.learn(from: [boseOut, mbpOut])
        check(learner.outputOrder[0].uid == boseOut.uid, "a name-only entry learns its device's UID")
        let renamed = dev(1, "68-F2-1F-0F-66-0E:output", "Bose QC Ultra", .output, .bluetooth, ch: 2, rate: 48_000)
        _ = learner.learn(from: [renamed])
        check(learner.outputOrder[0].name == "Bose QC Ultra", "a renamed device keeps its place via its UID")

        // Governor backs off harder each time
        var g3 = Governor()
        for i in 0..<4 { _ = g3.record(.output, now: now.addingTimeInterval(Double(i))) }
        check(abs(g3.remaining(.output, now: now.addingTimeInterval(3)) - 60) < 0.01, "first pause is 60 s")
        g3.resume(.output)
        for i in 0..<4 { _ = g3.record(.output, now: now.addingTimeInterval(100 + Double(i))) }
        check(abs(g3.remaining(.output, now: now.addingTimeInterval(103)) - 120) < 0.01, "a repeat fight within 10 min pauses 120 s")

        // The hover card's one-line history
        let story = RouteStory.lastMinutes([HistorySample(at: now.addingTimeInterval(-30), output: boseOut, input: mbpMic,
                                                          playing: [], recording: [])], minutes: 5, now: now)
        check(story.contains("steady on Big Bose") && story.hasPrefix("Since Audio Doctor started"), "steady history reads plainly")
        check(RouteStory.changes([HistorySample(at: now.addingTimeInterval(-30), output: boseOut, input: mbpMic, playing: [], recording: [])], minutes: 5, now: now) == nil,
              "the hover card has no line for a steady output")

        // Settings survive a save/load round trip
        let suite = UserDefaults(suiteName: "audio-doctor-selftest")!
        suite.removePersistentDomain(forName: "audio-doctor-selftest")
        var custom = s
        custom.enabled = false
        custom.outputOrder.swapAt(0, 1)
        SettingsStore.save(custom, suite)
        check(SettingsStore.load(suite) == custom, "settings round-trip")
        suite.removePersistentDomain(forName: "audio-doctor-selftest")

        MainActor.assumeIsolated {
            aCallIsAmberAndAStuckHeadsetRed()
            eachAppIsNamedWithTheMicItUses()
            anUnreadableListIsNotNobody()
            aMeterThatFailedIsNotLive()
            aFixNamesWhatItWillDo()
            slowSoundNeverHoldsTheApp()
            closingThePanelEndsTheMeters()
            aQuietRoomIsComparedAsMeasured()
            aWidgetButtonDoesWhatItSays()
            aSecondLaunchIsHeardOnce()
            thePanelFitsTheScreen()
            check(DoctorView.facts.places.contains { $0.url.path == DoctorModel.logURL.path }, "About points at the log this copy writes")
        }
        rehearsalLeavesNothingBehind()

        // Text size: a measurement written as a bare number would not follow it. Read
        // from the sources, so it runs only on a Mac that has them.
        TextSize.factor = 1.2
        check(abs(10.pt - 12) < 0.001 && abs(Theme.m - 14.4) < 0.001, "a measurement follows the text size")
        TextSize.factor = 1
        let raw = try! NSRegularExpression(pattern:
            #"(\.system\(size: |[wW]idth: |[hH]eight: |cornerRadius: |spacing: |minLength: |\.padding\((\.\w+, )?)[1-9][0-9]*(\.[0-9]+)?[,) ]"#)
        let ui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("UI")
        var stray: [String] = []
        for f in (try? FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil)) ?? []
            where !["IconArt.swift", "StatusController.swift"].contains(f.lastPathComponent) {
            for (n, line) in ((try? String(contentsOf: f, encoding: .utf8)) ?? "").components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//")[0]
                if code.contains("lineWidth") || code.contains("NSRect(") || code.contains("NSSize(") { continue }
                if raw.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil { stray.append("\(f.lastPathComponent):\(n + 1)") }
            }
        }
        check(stray.isEmpty, "bare measurements: \(stray.joined(separator: ", "))")

        print(failures == 0 ? "self-test: \(passes) passed" : "self-test: \(failures) FAILED, \(passes) passed")
        return failures == 0
    }
}
