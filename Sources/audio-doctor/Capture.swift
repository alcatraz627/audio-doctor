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
            live.append(("tab-\(name)", AnyView(TabProbe(model: model, tester: tester, tab: tab)), 620))
        }

        for p in DoctorView.tabs + DoctorView.settings {
            live.append(("window-\(p.id)", AnyView(DoctorView(model: model, tester: tester, fixed: p.id).frame(width: 680.pt, height: 640.pt)), 680.pt))
        }

        // Before the first read: a model that was never started has no snapshot.
        let fresh = DoctorModel(observeOnly: true)
        let checking: [Item] = [
            ("menu-checking", AnyView(MenuView(model: fresh, tester: tester, levels: LevelMonitor(model: fresh), openDoctor: {}).padding(1)), nil),
            ("hover-checking", AnyView(HoverCard(model: fresh).padding(1)), nil),
            ("tab-overview-checking", AnyView(TabProbe(model: fresh, tester: tester, tab: .overview)), 620),
        ]
        let slow: [Item] = [
            ("menu-slow", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            ("hover-slow", AnyView(HoverCard(model: model).padding(1)), nil),
            ("tab-overview-slow", AnyView(TabProbe(model: model, tester: tester, tab: .overview)), 620),
        ]
        let stuck: [Item] = [
            ("menu-stuck", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            ("hover-stuck", AnyView(HoverCard(model: model).padding(1)), nil),
            ("tab-overview-stuck", AnyView(TabProbe(model: model, tester: tester, tab: .overview)), 620),
        ]
        let busyFinding = Finding(id: "callmode", severity: .info, title: "Reconnecting Bose QC45",
                                  detail: "Try 2 of 3. Audio drops while it reconnects, and it can take up to a minute.", busy: true)
        let reconnect: [Item] = [
            ("finding-busy", AnyView(FindingRow(finding: busyFinding, compact: false) { _ in }
                .card(padding: Theme.l).frame(width: 600).padding(8)), 620),
        ]
        // The Test card with its own padding, so each wait reads at the size it has in the window.
        func testCard(_ name: String) -> Item { (name, AnyView(TestProbe(model: model, tester: tester)), 620) }
        func menu(_ name: String) -> Item {
            (name, AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil)
        }

        let phases: [(setup: () -> Void, items: [Item])] = [
            ({}, live),
            ({}, checking),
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
        runPhase(0, of: phases, into: dir)
    }

    private static func runPhase(_ i: Int, of phases: [(setup: () -> Void, items: [Item])], into dir: URL) {
        guard i < phases.count else {
            print("captured to \(dir.path)")
            NSApp.terminate(nil)
            return
        }
        phases[i].setup()
        render(phases[i].items, into: dir) { runPhase(i + 1, of: phases, into: dir) }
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
        .padding(16)
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The Test card alone, padded like a tab.
private struct TestProbe: View {
    let model: DoctorModel
    let tester: AudioTester

    var body: some View {
        TestCard(model: model, tester: tester)
            .padding(16)
            .frame(width: 620)
            .fixedSize(horizontal: false, vertical: true)
    }
}
