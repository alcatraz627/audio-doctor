/// What can be asked for on the command line. Anything else is answered with this list,
/// so a mistyped flag never starts the app.
enum Flags {
    enum Answer: Equatable { case go, help, wrong(String) }

    /// Each flag, the values it needs, and how many more it may take.
    private static let known: [(flag: String, needs: [String], more: [String], what: String)] = [
        ("--observe", [], [], "watch and explain, never change a device"),
        ("--open-doctor", [], [], "start with the window open"),
        ("--open-settings", [], [], "start with Settings open"),
        ("--auto-quit", ["seconds"], [], "quit after that long"),
        ("--dump", [], [], "print the devices, their formats and the apps using sound"),
        ("--self-test", [], [], "check the rules; exit 1 when one fails"),
        ("--capture", ["dir"], [], "draw every screen to pictures, with --observe"),
        ("--rehearse", ["dir", "steps"], [], "use the window by keys and clicks, out of sight"),
        ("--probe-cost", ["state"], ["seconds"], "measure what one state costs"),
        ("--solid", [], [], "with --probe-cost: draw the window in full"),
        ("--desk", [], [], "with --probe-cost: show a made-up call"),
        ("--levels-probe", [], ["seconds"], "print the level meters' readings"),
        ("--render-icon", ["dir"], [], "write the app icon as an .iconset"),
        ("--help", [], [], "this list"),
    ]

    static var usage: String {
        let rows = known.map { f in
            (([f.flag] + f.needs.map { "<\($0)>" } + f.more.map { "[\($0)]" }).joined(separator: " "), f.what)
        }
        let wide = rows.map(\.0.count).max() ?? 0
        return "usage: audio-doctor [flags]\nWith none, it starts the menu bar app.\n\n"
            + rows.map { "  " + $0.0.padding(toLength: wide + 2, withPad: " ", startingAt: 0) + $0.1 }.joined(separator: "\n")
    }

    /// Reads the arguments after the program's name. `-textSize large` and the like, one
    /// dash and a value, are the settings macOS lets any app be started with.
    static func read(_ args: [String]) -> Answer {
        var left = args[...]
        while let a = left.popFirst() {
            if ["--help", "-h", "-help", "help"].contains(a) { return .help }
            func value() -> Bool { left.first?.hasPrefix("-") == false }
            if let f = known.first(where: { $0.flag == a }) {
                for need in f.needs {
                    guard value() else { return .wrong("\(a) needs <\(need)>") }
                    left.removeFirst()
                }
                for _ in f.more where value() { left.removeFirst() }
            } else if a.hasPrefix("-"), !a.hasPrefix("--"), !left.isEmpty {
                left.removeFirst()
            } else {
                return .wrong("unknown: \(a)")
            }
        }
        return .go
    }
}
