import AppKit
import ClaudeMacKit
import SwiftUI

/// The choices that are saved as soon as they are made on screen. A run for
/// pictures or a rehearsal makes some of its own, and puts the owner's back.
@MainActor
enum OwnChoices {
    static let keys = ["windowPlace", "settings.last", "settings.search", "look", "textSize", DockPresence.switcherKey]

    /// Remembers them now, as saved: `-textSize large` on the command line is for
    /// this run and no choice of the owner's. Call what it returns to put them back.
    static func hold(in defaults: UserDefaults = .standard, domain: String = SingleInstance.bundleID) -> () -> Void {
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        return { for k in keys { defaults.set(saved[k], forKey: k) } }
    }
}

/// The app's window used by keys and clicks, out of sight, on a made-up desk.
/// It only watches, so no step can move anybody's sound.
@MainActor
enum Rehearsal {
    static func run(into dir: String, steps: String) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Bluetooth.mayAsk = false
        let model = DoctorModel(observeOnly: true), tester = AudioTester(live: false)
        model.poseForCapture(.music)
        let putBack = OwnChoices.hold()
        defer { putBack() }
        let w = KitRehearsal.stage(Scaled { DoctorView(model: model, tester: tester) }, NSSize(width: 680, height: 620))
        let play = KitRehearsal(into: dir) { w }
        play.state = { "at \(WindowPlace.shared.id), search \"\(DoctorView.search.query)\", on \(DoctorView.search.lit ?? "nothing"), \(LookStore.shared.size.rawValue)" }
        play.wait(1)
        return play.run(steps)
    }
}
