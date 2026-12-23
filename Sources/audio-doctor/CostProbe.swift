import AppKit
import ClaudeMacKit
import SwiftUI

/// `audio-doctor --probe-cost <state> [seconds]`: what the app costs in one state.
///
/// It puts the real panel or window on the screen, almost clear and deaf to the
/// mouse, so nothing is covered and nobody loses the keyboard. Sound is made up
/// (`LevelMonitor.rehearse`), so no permission is asked for and no mic is opened.
/// It never changes a device.
///
/// States: `closed`, `panel` (nothing playing), `panel-sound`, `overview`,
/// `priority`, `devices`, `activity`, and `overview-closed` (a window that was open and is now shut).
///
/// With `--solid` the window is drawn in full and its number is printed, for
/// `screencapture -l`. With `--desk` it shows the made-up call from `--capture`.
@MainActor
enum CostProbe {
    private struct Reading {
        var cpu = 0.0, wakeups = 0.0, memory = 0.0

        static func now() -> Reading {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) { p in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { return Reading() }
            var base = mach_timebase_info_data_t()
            mach_timebase_info(&base)
            let ticks = Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom)
            return Reading(cpu: ticks / 1e9, wakeups: Double(info.ri_pkg_idle_wkups + info.ri_interrupt_wkups),
                           memory: Double(info.ri_phys_footprint) / 1_048_576)
        }
    }

    static func run(state: String, seconds: Double) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)   // never the front app: started from a shell, any other kind takes the keyboard
        _ = LookStore.shared   // reads the text size
        let model = DoctorModel(observeOnly: true), tester = AudioTester()
        let levels = LevelMonitor(model: model)
        Bluetooth.mayAsk = false
        if CommandLine.arguments.contains("--desk") { model.poseForCapture(.call) } else { model.start() }

        var window: NSWindow?
        func show<V: View>(_ view: V, size: NSSize?) {
            let host = NSHostingController(rootView: Scaled { view })
            if size == nil { host.sizingOptions = [.preferredContentSize] }
            let w: NSWindow = size == nil ? HangingPanel(interactive: false)
                : NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.ignoresMouseEvents = true
            w.contentViewController = host
            w.setContentSize(size ?? host.view.fittingSize)
            w.setFrameOrigin(NSScreen.main?.visibleFrame.origin ?? .zero)
            w.alphaValue = CommandLine.arguments.contains("--solid") ? 1 : 0.02
            w.orderFrontRegardless()
            window = w
            if w.alphaValue == 1 { print("window \(w.windowNumber)"); fflush(stdout) }
        }
        switch state {
        case "panel": show(MenuView(model: model, tester: tester, levels: levels, openDoctor: {}), size: nil)
        case "panel-sound":
            levels.rehearse()
            show(MenuView(model: model, tester: tester, levels: levels, openDoctor: {}), size: nil)
        case "overview", "overview-closed":
            show(ScrollView { OverviewTab(model: model, tester: tester).padding(16) }, size: NSSize(width: 660, height: 620))
        case "priority": show(ScrollView { PriorityTab(model: model).padding(16) }, size: NSSize(width: 660, height: 360))
        case "devices": show(ScrollView { DevicesTab(model: model).padding(16) }, size: NSSize(width: 660, height: 360))
        case "activity": show(ActivityTab(model: model).padding(16), size: NSSize(width: 660, height: 620))
        default: break
        }
        // Opening is not what is measured, so let it settle first.
        after(4) {
            if state == "overview-closed" { window?.close() }
            after(1) {
                let seen = window?.occlusionState.contains(.visible) == true
                let a = Reading.now(), start = Date()
                after(seconds) {
                    let b = Reading.now(), took = Date().timeIntervalSince(start)
                    print(String(format: "%@: %.2f%% of a core, %.1f wakeups/s, %.0f MB, on screen: %@", state,
                                 (b.cpu - a.cpu) / took * 100, (b.wakeups - a.wakeups) / took, b.memory, seen ? "yes" : "no"))
                    exit(0)
                }
            }
        }
        app.run()
    }

    private static func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }
}
