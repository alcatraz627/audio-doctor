import AppKit
import ClaudeMacKit

// audio-doctor entry point.
//
//   --self-test   run the policy assertions, exit 0 on pass, 1 on failure
//   --dump        print what CoreAudio reports right now, then exit
//   --levels-probe [s]  run the Levels meters for s seconds and print readings
//   --probe-cost <state> [s]  what the app costs in one state (CostProbe.swift)
//   --rehearse <dir> "steps"  use the real window by keys and clicks, out of sight (KitRehearsal)
//   --render-icon <dir>  write the app icon as an .iconset (build.sh turns it into .icns)
//   (default)     start the menu-bar app
//
// Manual NSApplication bootstrap rather than @main, matching sys-monitor: the
// .app's Info.plist (from build.sh) carries LSUIElement so there is no Dock icon.

let args = CommandLine.arguments

if args.contains("--self-test") {
    exit(SelfTest.run() ? 0 : 1)
}

if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
    do {
        try MainActor.assumeIsolated { try IconArt.writeIconset(to: URL(fileURLWithPath: args[i + 1])) }
        exit(0)
    } catch {
        print("render-icon failed: \(error)")
        exit(1)
    }
}

if let i = args.firstIndex(of: "--levels-probe") {
    let secs = i + 1 < args.count ? Double(args[i + 1]) ?? 6 : 6
    MainActor.assumeIsolated { LevelProbe.run(seconds: secs) }
    exit(0)
}

if let i = args.firstIndex(of: "--probe-cost"), i + 1 < args.count {
    let secs = i + 2 < args.count ? Double(args[i + 2]) ?? 20 : 20
    MainActor.assumeIsolated { CostProbe.run(state: args[i + 1], seconds: secs) }
    exit(0)
}

if let i = args.firstIndex(of: "--rehearse"), i + 2 < args.count {
    exit(MainActor.assumeIsolated { Rehearsal.run(into: args[i + 1], steps: args[i + 2]) })
}

if args.contains("--dump") {
    MainActor.assumeIsolated { Dump.run() }
    exit(0)
}

// Two copies would each move the sound back to their own choice of device.
// `--observe` only watches, so it may run beside the real one.
if !args.contains("--observe"),
   !SingleInstance.claim(in: URL.applicationSupportDirectory.appendingPathComponent("Audio Doctor")) {
    print("Audio Doctor is already running; showing its window.")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
