import Foundation

/// What the desktop widget shows, written by the app. The widget compiles this
/// file too, so it uses nothing else of the app.
struct SoundState: Codable, Equatable {
    /// One direction of the sound: the device in use, why it is that one, and
    /// what the button would move to.
    struct Side: Codable, Equatable {
        var name: String
        var symbol: String
        var why: String
        var next: String?
    }
    var word: String
    /// 0 well, 1 worth a look, 2 broken.
    var level: Int
    var healing: Bool
    var output: Side?
    var input: Side?
    /// 0 to 1, or nil when the device has no volume to set.
    var volume: Double?

    /// A change of any of these is worth a redraw. The volume is not.
    var headline: String {
        [word, healing ? "on" : "off", output?.name ?? "", output?.next ?? "", input?.name ?? "", input?.next ?? ""].joined(separator: "|")
    }

    /// Whether a button drawn from `drawn` still names the device it would move to.
    /// A widget can stay on the desktop for a while after its device has gone.
    func offers(as drawn: SoundState?, _ side: KeyPath<SoundState, Side?>) -> Bool {
        guard let next = self[keyPath: side]?.next else { return false }
        return drawn?[keyPath: side]?.next == next
    }
}
