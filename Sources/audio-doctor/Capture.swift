import AppKit
import SwiftUI

/// `audio-doctor --capture <dir>`: render the menu panel, hover card, and
/// every Doctor tab to PNG from live data, in light and dark, then quit.
/// Lets the UI be checked without screenshotting the whole screen.
@MainActor
enum Capture {
    static func run(into dir: URL, model: DoctorModel, tester: AudioTester) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tabs: [(String, DoctorView.Tab)] = DoctorView.Tab.allCases.map { ($0.rawValue.lowercased(), $0) }
        var views: [(String, AnyView, CGFloat?)] = [
            ("menu", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model), openDoctor: {}).padding(1)), nil),
            // The Levels card with a sample reading, since a capture run never starts the meters.
            ("menu-levels", AnyView(MenuView(model: model, tester: tester, levels: LevelMonitor(model: model, fixed: .sample),
                                             openDoctor: {}).padding(1)), nil),
            ("hover", AnyView(HoverCard(model: model).padding(1)), nil),
        ]
        for (name, tab) in tabs {
            views.append(("tab-\(name)", AnyView(TabProbe(model: model, tester: tester, tab: tab)), 620))
        }
        var pending = views.count * 2
        for (name, view, width) in views {
            for dark in [false, true] {
                // cacheDisplay captures the view alone, so it needs its own backdrop.
                let host = NSHostingView(rootView: view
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
                        if pending == 0 {
                            print("captured \(views.count * 2) images to \(dir.path)")
                            NSApp.terminate(nil)
                        }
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
            case .settings: SettingsTab(model: model)
            }
        }
        .padding(16)
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
    }
}
