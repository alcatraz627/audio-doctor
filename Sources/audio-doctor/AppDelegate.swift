import AppKit
import ClaudeMacKit
import SwiftUI

/// Starts the app: the model, the menu-bar controller, and the Doctor window.
///
/// Normally the app lives only in the menu bar. While the Doctor window is
/// open it becomes a regular app, with a Dock icon and a place in ⌘-Tab,
/// and drops back to menu-bar-only when the window closes.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: DoctorModel!
    private let tester = AudioTester()
    private var status: StatusController!
    private var window: NSWindow?
    private var widget: DesktopWidget?
    private var autoQuit: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        let args = CommandLine.arguments
        NSApp.applicationIconImage = IconArt.appIconImage()
        model = DoctorModel(observeOnly: args.contains("--observe"))
        tester.onActiveChange = { [weak model] active in model?.testerActive(active) }
        status = StatusController(model: model, tester: tester, openSettings: { [weak self] in self?.showSettings() },
                                  openDoctor: { [weak self] in self?.showDoctor() })
        LookStore.shared.look.apply()
        AppMenu.install(appName: "Audio Doctor", settings: (self, #selector(showSettings)))
        SingleInstance.whenAsked { [weak self] in self?.showDoctor() }
        model.start()
        widget = DesktopWidget(model: model)

        if let i = args.firstIndex(of: "--capture"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [model, tester] in
                MainActor.assumeIsolated { Capture.run(into: dir, model: model!, tester: tester) }
            }
        }
        if args.contains("--open-doctor") { showDoctor() }
        if args.contains("--open-settings") { showSettings() }
        // --auto-quit N: the dev instance quits itself so it is never left running.
        if let i = args.firstIndex(of: "--auto-quit"), i + 1 < args.count, let secs = Double(args[i + 1]) {
            autoQuit = Timer.scheduledTimer(withTimeInterval: secs, repeats: false) { _ in NSApp.terminate(nil) }
        }
    }

    /// Reopening the app from Finder or Spotlight opens the Doctor window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDoctor()
        return false
    }

    /// Settings is a tab of the one window.
    @objc func showSettings() {
        WindowPlace.shared.openSettings()
        showDoctor()
    }

    func showDoctor() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Audio Doctor"
            w.titlebarAppearsTransparent = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentViewController = NSHostingController(rootView: Scaled { [model, tester] in
                DoctorView(model: model!, tester: tester)
            })
            w.setContentSize(NSSize(width: 680, height: 620))
            w.center()
            w.setFrameAutosaveName("AudioDoctorWindow")
            DockPresence.decorate(w)
            window = w
        }
        DockPresence.windowOpened()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        tester.stop()
        DockPresence.windowClosed()
    }
}
