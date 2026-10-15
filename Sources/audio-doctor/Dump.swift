import Foundation

/// `audio-doctor --dump`: print the raw picture CoreAudio gives us. Useful for
/// checking a device's UID and format without opening the app.
@MainActor
enum Dump {
    static func run() {
        let snap = AudioSystem().snapshot()
        for dir in Direction.allCases {
            print("== \(dir.label) ==")
            for d in snap.devices(dir) {
                let mark = snap.current(dir)?.id == d.id ? "*" : " "
                let bt = d.bluetoothAddress.map { " bt=\($0)" } ?? ""
                let call = d.isInCallMode ? " CALL-MODE" : ""
                print("\(mark) \(d.name)  [\(d.transport.label)] \(d.formatLabel)  running=\(d.isRunning)\(call)")
                print("    uid=\(d.uid)\(bt)")
            }
        }
        print("== Apps using audio ==")
        if snap.clients.isEmpty { print("  (none)") }
        for c in snap.clients {
            let outs = c.outputDeviceIDs.compactMap { snap.device(objectID: $0, .output)?.name }
            let ins = c.inputDeviceIDs.compactMap { snap.device(objectID: $0, .input)?.name }
            print("  \(c.name) (pid \(c.pid), \(c.bundleID ?? "?")) play=\(c.isPlaying) rec=\(c.isRecording) out=\(outs) in=\(ins)")
        }
    }
}

/// `audio-doctor --levels-probe [seconds]`: run the Levels card's meters for a
/// few seconds without any UI and print what they read, once a second. Watches
/// only; never changes devices.
@MainActor
enum LevelProbe {
    static func run(seconds: Double) {
        let model = DoctorModel(observeOnly: true)
        model.start()
        let levels = LevelMonitor(model: model)
        levels.start()
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let r = levels.reading
            let bands = r.bands.map { String(format: "%.0f", $0 * 9) }.joined()
            print(String(format: "out L %.2f R %.2f  mic %.2f (%@)  blocked=%@  bands %@",
                         r.left, r.right, r.mic, r.micMetering ? "on" : "off", r.outputBlocked ? "yes" : "no", bands))
        }
        levels.stop()
    }
}
