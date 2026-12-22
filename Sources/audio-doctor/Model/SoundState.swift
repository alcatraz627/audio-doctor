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
    var headline: String { [word, healing ? "on" : "off", output?.name ?? "", input?.name ?? ""].joined(separator: "|") }
}
