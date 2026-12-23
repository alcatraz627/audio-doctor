import AppKit
import ClaudeMacKit
import SwiftUI

/// The app's window used by keys and clicks, out of sight, on a made-up desk.
/// It only watches, so no step can move anybody's sound.
@MainActor
enum Rehearsal {
    static func run(into dir: String, steps: String) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Bluetooth.mayAsk = false
        let model = DoctorModel(observeOnly: true), tester = AudioTester()
        model.poseForCapture(.music)
        // The real choices of page, look and size are put back afterwards.
        let kept = ["windowPlace", "settings.last", "settings.search", "look", "textSize"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (k, v) in kept { UserDefaults.standard.set(v, forKey: k) } }
        let w = KitRehearsal.stage(Scaled { DoctorView(model: model, tester: tester) }, NSSize(width: 680, height: 620))
        let play = KitRehearsal(into: dir) { w }
        play.state = { "at \(WindowPlace.shared.id), search \"\(DoctorView.search.query)\", on \(DoctorView.search.lit ?? "nothing"), \(LookStore.shared.size.rawValue)" }
        play.wait(1)
        return play.run(steps)
    }
}
