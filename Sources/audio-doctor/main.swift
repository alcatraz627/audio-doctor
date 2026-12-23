import AppKit
import ClaudeMacKit
import Foundation

// audio-doctor entry point.
//
// With no flags it starts the menu-bar app. Flags.swift lists the rest, and `--help` prints them.
//
// Manual NSApplication bootstrap rather than @main, matching sys-monitor: the
// .app's Info.plist (from build.sh) carries LSUIElement so there is no Dock icon.

let args = CommandLine.arguments

switch Flags.read(Array(args.dropFirst())) {
case .go: break
case .help:
    print(Flags.usage)
    exit(0)
case .wrong(let what):
    FileHandle.standardError.write(Data("audio-doctor: \(what)\n\n\(Flags.usage)\n".utf8))
    exit(64)
}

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

if !MainActor.assumeIsolated({ Handoff.claim(args, in: URL.applicationSupportDirectory.appendingPathComponent("Audio Doctor")) }) {
    print("Audio Doctor is already running; showing its window.")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // macOS brings a program started from a shell to the front, where it takes the keyboard. A picture run must not.
    app.setActivationPolicy(args.contains("--capture") ? .prohibited : .accessory)
    withExtendedLifetime(delegate) { app.run() }
}
