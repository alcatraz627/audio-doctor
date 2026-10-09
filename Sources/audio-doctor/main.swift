import AppKit

// audio-doctor entry point.
//
//   --self-test   run the policy assertions, exit 0 on pass, 1 on failure
//   --dump        print what CoreAudio reports right now, then exit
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

if args.contains("--dump") {
    MainActor.assumeIsolated { Dump.run() }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
