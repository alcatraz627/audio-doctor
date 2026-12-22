import SwiftUI
import WidgetKit

/// Draws the widget to pictures, in each state, dark and light.
@main
struct Preview {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "."
        let cost = AppCost(id: "a", name: "Audio Doctor", cpu: 0.002, mem: 69, hours: [.init(h: 1, c: 8, w: 0, s: 3600)])
        let mic = SoundState.Side(name: "Brio 100", symbol: "mic.fill", why: "First connected device in your list", next: "MacBook Pro Microphone")
        let good = SoundState(word: "Sound is well", level: 0, healing: true,
                              output: .init(name: "Bose QC45", symbol: "headphones", why: "First connected device in your list", next: "JBL Go 3"), input: mic, volume: 0.6)
        var bad = good, off = good, alone = good
        bad.word = "Bose QC45 is stuck in call mode"; bad.level = 1
        off.healing = false; off.word = "Healing is off"; off.output?.why = "Healing is off, so it stays where macOS put it"
        alone.output = .init(name: "MacBook Pro Speakers", symbol: "laptopcomputer", why: "The only one connected", next: nil); alone.input = nil; alone.volume = nil
        var laptop = good
        laptop.output = .init(name: "MacBook Pro Speakers", symbol: "laptopcomputer", why: "Automatic. Bose QC Ultra 2 HP (USB) isn't connected.", next: nil)
        laptop.input = .init(name: "MacBook Pro Microphone", symbol: "mic.fill", why: "Automatic. Bose QC Ultra 2 HP (USB) isn't connected.", next: nil)
        let all: [(String, SoundState?)] = [("good", good), ("call", bad), ("off", off), ("alone", alone), ("laptop", laptop), ("none", nil)]
        for (n, s) in all {
            WidgetShots.draw(n, [.systemSmall, .systemMedium], to: out) { SoundView(family: $0, entry: .init(date: Date(), state: s, cost: cost)) }
        }
    }
}
