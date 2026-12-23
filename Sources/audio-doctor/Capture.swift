import AppKit
import SwiftUI

/// `audio-doctor --capture <dir>`: render the menu panel, hover card, and
/// every Doctor tab to PNG from live data, in light and dark, then quit.
/// Lets the UI be checked without screenshotting the whole screen.
///
/// It also renders the waiting states (first read, slow and stuck reads, the
/// sound tests mid-run, a reconnect in progress) and the panel's foot hint.
@MainActor
enum Capture {
    typealias Item = (name: String, view: AnyView, width: CGFloat?)

    static func run(into dir: URL, model: DoctorModel, tester: AudioTester) {
        Bluetooth.mayAsk = false
        let putBack = OwnChoices.hold()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tabs: [(String, DoctorView.Tab)] = DoctorView.Tab.allCases.map { ($0.rawValue.lowercased(), $0) }
        var live: [Item] = [
            ("menu", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            // The Levels card with a sample reading, since a capture run never starts the meters.
            ("menu-levels", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model, fixed: .sample),
                                             openDoctor: {}).padding(1)), nil),
            // The foot line while the pointer rests on a control; a render cannot hover, so the hint is set up front.
            ("menu-hint", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model),
                                           hint: "Switch to Brio 100 (will pin)", openDoctor: {}).padding(1)), nil),
            ("hover", AnyView(HoverCard(model: model).padding(1)), nil),
        ]
        for (name, tab) in tabs {
            live.append(("tab-\(name)", AnyView(TabProbe(model: model, tester: tester, tab: tab)), 680.pt))
        }

        for p in DoctorView.tabs + DoctorView.settings {
            live.append(("window-\(p.id)", AnyView(DoctorView(model: model, tester: tester, fixed: p.id).frame(width: 680.pt, height: 640.pt)), 680.pt))
        }

        // Before the first read: a model that was never started has no snapshot.
        let fresh = DoctorModel(observeOnly: true)
        let checking: [Item] = [
            ("menu-checking", AnyView(MenuView(model: fresh, tester: tester, levels: LevelMonitor(model: fresh), openDoctor: {}).padding(1)), nil),
            ("hover-checking", AnyView(HoverCard(model: fresh).padding(1)), nil),
            ("tab-overview-checking", AnyView(TabProbe(model: fresh, tester: tester, tab: .overview)), 680.pt),
        ]
        let slow: [Item] = [
            ("menu-slow", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            ("hover-slow", AnyView(HoverCard(model: model).padding(1)), nil),
            ("tab-overview-slow", AnyView(TabProbe(model: model, tester: tester, tab: .overview)), 680.pt),
        ]
        let stuck: [Item] = [
            ("menu-stuck", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            ("hover-stuck", AnyView(HoverCard(model: model).padding(1)), nil),
            ("tab-overview-stuck", AnyView(TabProbe(model: model, tester: tester, tab: .overview)), 680.pt),
        ]
        let busyFinding = Finding(id: "callmode", severity: .info, title: "Reconnecting Bose QC45",
                                  detail: "Try 2 of 3. Audio drops while it reconnects, and it can take up to a minute.", busy: true)
        let reconnect: [Item] = [
            ("finding-busy", AnyView(FindingRow(finding: busyFinding, compact: false) { _ in }
                .card(padding: Theme.l).frame(width: 600).padding(8)), 680.pt),
        ]
        // The Test card with its own padding, so each wait reads at the size it has in the window.
        func testCard(_ name: String) -> Item { (name, AnyView(TestProbe(model: model, tester: tester)), 680.pt) }
        func menu(_ name: String) -> Item {
            (name, AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil)
        }

        let phases: [(setup: () -> Void, items: [Item])] = [
            ({}, live),
            ({ DoctorView.search.query = "headset"; DoctorView.search.step(1) }, [
                ("window-search", AnyView(DoctorView(model: model, tester: tester, fixed: "healing").frame(width: 680.pt, height: 640.pt)), 680.pt)]),
            ({ DoctorView.search.clear() }, checking),
            ({ model.poseForCapture(slowRead: true, readStuck: false) }, slow),
            ({ model.poseForCapture(slowRead: true, readStuck: true) }, stuck),
            ({ model.poseForCapture(slowRead: false, readStuck: false) }, reconnect),
            ({ tester.poseForCapture(mode: .tone(.left), checkingStereo: true) }, [testCard("test-stereocheck")]),
            ({ tester.poseForCapture(waitingForMic: .echo) }, [testCard("test-permission")]),
            ({ tester.poseForCapture(waitingForMic: .meter) }, [testCard("test-permission-level"), menu("menu-test-permission")]),
            ({ tester.poseForCapture(mode: .recording, secondsLeft: 3) }, [testCard("test-recording")]),
            ({ tester.poseForCapture(mode: .playing, secondsLeft: 3) }, [testCard("test-playing")]),
            ({ tester.poseForCapture(notice: "Level test ended after 20 seconds") }, [testCard("test-notice")]),
        ]
        runPhase(0, of: phases + posed(model: model, tester: tester), into: dir) {
            putBack()
            print("captured to \(dir.path)")
            NSApp.terminate(nil)
        }
    }

    /// The same screens with a made-up desk behind them, and each thing the pointer can light, lit.
    private static func posed(model: DoctorModel, tester: AudioTester) -> [(setup: () -> Void, items: [Item])] {
        // Each desk with the sound it would have: a mic is metered only in the call.
        let sound = LevelMonitor(model: model, fixed: .sample), music = LevelMonitor(model: model, fixed: .playingOnly)
        let silent = LevelMonitor(model: model, fixed: LevelMonitor.Reading())
        var failed = LevelMonitor.Reading()
        failed.outputFailed = true
        let noOutput = LevelMonitor(model: model, fixed: failed)
        var held = LevelMonitor.Reading()
        (held.outputRunning, held.outputBlocked) = (true, true)
        let blocked = LevelMonitor(model: model, fixed: held)
        func menu(_ levels: LevelMonitor) -> AnyView {
            AnyView(MenuView(model: model, tester: tester, levels: levels, openDoctor: {}).padding(1))
        }
        func tab<V: View>(_ v: @autoclosure @escaping () -> V) -> AnyView { AnyView(Later { v() }.padding(20.pt).frame(width: 680.pt).fixedSize(horizontal: false, vertical: true)) }
        func levels(_ spot: LevelsCard.Spot) -> AnyView {
            AnyView(Later { LevelsCard(levels: sound, output: model.snapshot.current(.output), call: .call, spot: spot) }.frame(width: 316.pt).padding(12))
        }
        func scene(_ name: String, _ levels: LevelMonitor) -> [Item] {
            [("\(name)-menu", menu(levels), nil), ("\(name)-hover", AnyView(HoverCard(model: model).padding(1)), nil),
             ("\(name)-overview", tab(OverviewTab(model: model, tester: tester)), 680.pt),
             ("\(name)-priority", tab(PriorityTab(model: model)), 680.pt),
             ("\(name)-devices", tab(DevicesTab(model: model)), 680.pt),
             ("\(name)-activity", tab(ActivityTab(model: model)), 680.pt)]
        }
        // As the owner sees them, with healing on. It is never started, so it changes nothing.
        let own = DoctorModel(observeOnly: false)
        let chrome = "app-\(DoctorModel.Scene.chromePID)"
        let bose = DoctorModel.Scene.bose
        func row(_ d: DeviceInfo, hidden: Bool = false, hover: Bool) -> some View {
            DeviceRow(device: d, hidden: hidden, inUse: !hidden, rank: hidden ? nil : 0, users: hidden ? [] : model.snapshot.clients, hover: hover) { _ in }
        }
        func rank(_ i: Int, _ name: String, _ symbol: String, inUse: Bool, hover: Bool) -> some View {
            PriorityRow(index: i, name: name, symbol: symbol, connected: inUse, inUse: inUse, hidden: false, last: 2, move: { _ in }, remove: {},
                        hover: hover).frame(height: OrderList.rowH)
        }
        return [
            ({ tester.poseForCapture(); model.poseForCapture(.music) }, scene("music", music) + [("music-menu-blocked", menu(blocked), nil)]),
            ({ model.poseForCapture(.empty) }, scene("empty", silent)),
            ({ model.poseForCapture(.stuck) }, scene("stuckcall", music)),
            ({ model.poseForCapture(.unread) }, scene("unread", noOutput)),
            ({ model.poseForCapture(.call); own.poseForCapture(.call) }, scene("call", sound) + [
                ("call-activity-filtered", tab(ActivityTab(model: model, filter: { var f = EventFilter(); f.press(.warning); return f }())), 680.pt),
                ("call-window-activity", AnyView(Later { DoctorView(model: model, tester: tester, fixed: "activity") }.frame(width: 680.pt, height: 640.pt)), 680.pt),
                ("call-window-overview", AnyView(Later { DoctorView(model: model, tester: tester, fixed: "overview") }.frame(width: 680.pt, height: 640.pt)), 680.pt),
                ("own-menu", AnyView(Later { MenuView(model: own, tester: tester, levels: sound, openDoctor: {}) }.padding(1)), nil),
                ("own-hover", AnyView(Later { HoverCard(model: own) }.padding(1)), nil),
                // A screen with less room than the panel would like.
                ("call-menu-short", AnyView(MenuView(model: model, tester: tester, levels: sound, room: 420, openDoctor: {}).padding(1)), nil),
                ("lit-route-app", tab(OverviewTab(model: model, tester: tester, pointed: chrome)), 680.pt),
                ("lit-route-device", tab(OverviewTab(model: model, tester: tester, pointed: "spk-\(bose.id)")), 680.pt),
                ("lit-meter", levels(.left), nil), ("lit-band", levels(.band(14)), nil), ("lit-band-lost", levels(.band(33)), nil),
                ("lit-mic-strip", levels(.moment(60)), nil),
                ("lit-timeline", tab(ActivityTab(model: model, pointer: 400)), 680.pt),
                ("lit-event", tab(ActivityTab(model: model, row: 3)), 680.pt),
                ("lit-rows", AnyView(Later { VStack(spacing: 4) {
                    rank(0, "Big Bose", "headphones", inUse: true, hover: true)
                    rank(1, "OnePlus Buds Pro 3", "earbuds", inUse: false, hover: true)
                    rank(2, "JBL Go 3", "hifispeaker.fill", inUse: false, hover: false)
                    Divider()
                    row(bose, hover: true)
                    row(DoctorModel.Scene.lg, hidden: true, hover: true)
                    row(DoctorModel.Scene.lg, hidden: true, hover: false)
                } }.frame(width: 250.pt).padding(16)), nil),
            ]),
        ]
    }

    private static func runPhase(_ i: Int, of phases: [(setup: () -> Void, items: [Item])], into dir: URL, done: @escaping () -> Void) {
        guard i < phases.count else { return done() }
        phases[i].setup()
        render(phases[i].items, into: dir) { runPhase(i + 1, of: phases, into: dir, done: done) }
    }

    private static func render(_ items: [Item], into dir: URL, done: @escaping () -> Void) {
        var pending = items.count * 2
        for (name, view, width) in items {
            for dark in [false, true] {
                // cacheDisplay captures the view alone, so it needs its own backdrop.
                let host = NSHostingView(rootView: Scaled { view }
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, dark ? .dark : .light))
                if let width { host.frame.size.width = width }
                let fit = host.fittingSize
                let frame = NSRect(x: 0, y: 0, width: width ?? fit.width, height: max(fit.height, 40))
                let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
                window.orderFrontRegardless()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    MainActor.assumeIsolated {
                        let v = window.contentView!
                        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                            v.cacheDisplay(in: v.bounds, to: rep)
                            let file = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
                            try? rep.representation(using: .png, properties: [:])?.write(to: file)
                        }
                        window.orderOut(nil)
                        pending -= 1
                        if pending == 0 { done() }
                    }
                }
            }
        }
    }
}

/// Makes its view when it is drawn, by which time the made-up desk is in place.
private struct Later<V: View>: View {
    let make: () -> V
    init(@ViewBuilder _ make: @escaping () -> V) { self.make = make }
    var body: some View { make() }
}

/// One Doctor tab rendered at its natural height (no scroll view), for capture.
private struct TabProbe: View {
    let model: DoctorModel
    let tester: AudioTester
    let tab: DoctorView.Tab

    var body: some View {
        Group {
            switch tab {
            case .overview: OverviewTab(model: model, tester: tester)
            case .priority: PriorityTab(model: model)
            case .devices: DevicesTab(model: model)
            case .activity: ActivityTab(model: model)
            }
        }
        .padding(20.pt)
        .frame(width: 680.pt)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The Test card alone, padded like a tab.
private struct TestProbe: View {
    let model: DoctorModel
    let tester: AudioTester

    var body: some View {
        TestCard(model: model, tester: tester)
            .padding(20.pt)
            .frame(width: 680.pt)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension DoctorModel {
    /// A made-up desk for pictures: devices, apps, a history and a log that agree with each other.
    struct Scene {
        var snapshot = AudioSnapshot()
        var history: [HistorySample] = []
        var log: [LogEntry] = []
        var settings = DoctorSettings.defaults
        var overrides: [Direction: DeviceRef] = [:]
        var volume: Float?
        var lastHeal: (text: String, at: Date)?

        static let chromePID: Int32 = 501
        static let bose = SelfTest.boseOut, lg = SelfTest.lg

        private static func app(_ pid: Int32, _ id: String, _ name: String, out: UInt32?, mic: UInt32?) -> ClientInfo {
            ClientInfo(pid: pid, bundleID: id, name: name, outputDeviceIDs: out.map { [$0] } ?? [], inputDeviceIDs: mic.map { [$0] } ?? [],
                       isPlaying: out != nil, isRecording: mic != nil)
        }

        /// Music on the headset, in stereo, with the built-in mic idle.
        static var music: Scene { make(call: false) }
        /// A browser call that opened the headset's own mic and dropped it to call mode.
        static var call: Scene { make(call: true) }
        /// The call has ended and the headset has not come back to stereo.
        static var stuck: Scene {
            var s = make(call: true)
            s.overrides = [:]
            s.snapshot.defaultInputID = SelfTest.mbpMic.objectID
            s.snapshot.clients = s.snapshot.clients.filter { !$0.isRecording }
            s.history.append(HistorySample(s.snapshot, at: Date().addingTimeInterval(-40)))
            return s
        }
        /// macOS won't say which apps use sound.
        static var unread: Scene {
            var s = make(call: false)
            s.snapshot.clients = []
            s.snapshot.clientsAvailable = false
            return s
        }
        /// Nothing connected, nothing listed, nothing yet.
        static var empty: Scene {
            var s = Scene()
            s.snapshot.takenAt = Date()
            s.settings.outputOrder = []
            s.settings.inputOrder = []
            s.settings.hidden = []
            return s
        }

        private static func make(call: Bool) -> Scene {
            let t = SelfTest.self, now = Date()
            func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
            let music = app(502, "com.apple.Music", "Music", out: 1, mic: nil)
            let chrome = app(chromePID, "com.google.Chrome", "Google Chrome", out: 1, mic: 2)
            var s = Scene()
            s.snapshot = AudioSnapshot(devices: [call ? t.boseOutCall : t.boseOut, t.boseMic, t.jblGo, t.mbpOut, t.mbpMic, t.lg, t.brio],
                                       defaultOutputID: 1, defaultInputID: call ? 2 : 6, clients: call ? [chrome, music] : [music])
            s.snapshot.takenAt = now
            s.volume = 0.62
            func sample(_ m: Double, _ out: DeviceInfo, _ mic: DeviceInfo, _ play: [String], _ rec: [String]) -> HistorySample {
                HistorySample(at: ago(m), output: out, input: mic, playing: play, recording: rec)
            }
            s.history = [sample(9.2, t.mbpOut, t.mbpMic, [], []), sample(7.4, t.boseOut, t.mbpMic, [], []),
                         sample(6.8, t.boseOut, t.mbpMic, ["Music"], []),
                         HistorySample(at: ago(5.2), output: nil, input: nil, playing: [], recording: [], gap: true),
                         sample(4.4, t.boseOut, t.mbpMic, ["Music"], [])]
            if call {
                s.history.append(HistorySample(s.snapshot, at: ago(2.1)))
                // Automatic never picks this mic while there is another, so somebody did.
                s.overrides = [.input: DeviceRef(t.boseMic)]
            }
            func entry(_ m: Double, _ k: LogEntry.Kind, _ text: String) -> LogEntry { LogEntry(at: ago(m), kind: k, text: text) }
            s.log = [entry(4.4, .info, "Mac woke up; waiting 10 s for devices to settle"), entry(5.2, .info, "Mac going to sleep"),
                     entry(6.8, .app, "Music started playing on Big Bose"),
                     entry(7.4, .healed, "Output: MacBook Pro Speakers → Big Bose (top of your output list)"),
                     entry(7.5, .device, "Big Bose connected"), entry(9.2, .info, "Started")]
            if call {
                s.log = [entry(1.4, .warning, "macOS refused to switch input to JBL Go 3"),
                         entry(2.0, .quality, "Big Bose dropped to call mode (mono · 16 kHz)"),
                         entry(2.1, .app, "Google Chrome started using Big Bose")] + s.log
            }
            s.lastHeal = ("Output: MacBook Pro Speakers → Big Bose (top of your output list)", ago(7.4))
            return s
        }
    }
}
