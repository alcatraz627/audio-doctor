import AppIntents
import SwiftUI
import WidgetKit

// The desktop widget: where sound goes and comes from, why, and a button to
// move each on. The app writes the file it reads, only when something changed.

let app = "dev.audio-doctor.menubar"

struct NextOutput: AppIntent {
    static let title: LocalizedStringResource = "Next output"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await Drawn.send("NextOutput", if: \.output); return .result() }
}
struct NextMic: AppIntent {
    static let title: LocalizedStringResource = "Next microphone"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await Drawn.send("NextMic", if: \.input); return .result() }
}
// Two buttons and not one that flips: the widget may be drawn before healing was changed elsewhere.
struct PauseHealing: AppIntent {
    static let title: LocalizedStringResource = "Pause healing"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await WidgetWord.send("HealingOff", to: app); return .result() }
}
struct ResumeHealing: AppIntent {
    static let title: LocalizedStringResource = "Resume healing"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await WidgetWord.send("HealingOn", to: app); return .result() }
}

/// What the widget on the desktop shows, kept from when it was drawn. A button
/// that names a device is passed on only while the app still means that device;
/// otherwise the press only draws the widget again, with the right name.
enum Drawn {
    private static let key = "drawn"

    static func keep(_ state: SoundState?) { UserDefaults.standard.set(state.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }

    static func send(_ word: String, if side: KeyPath<SoundState, SoundState.Side?>) async {
        let drawn = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SoundState.self, from: $0) }
        guard SoundEntry.now().state?.offers(as: drawn, side) == true else { return }
        await WidgetWord.send(word, to: app)
    }
}

struct SoundEntry: TimelineEntry {
    let date: Date
    var state: SoundState?
    var cost: AppCost?

    static func now() -> SoundEntry {
        SoundEntry(date: Date(), state: WidgetFiles.state("Audio Doctor", as: SoundState.self, while: app)?.value, cost: WidgetFiles.cost(of: app))
    }
}

struct SoundProvider: TimelineProvider {
    func placeholder(in context: Context) -> SoundEntry { SoundEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (SoundEntry) -> Void) { completion(.now()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SoundEntry>) -> Void) {
        let entry = SoundEntry.now()
        Drawn.keep(entry.state)
        // The app asks for a redraw when a device changes. This is for the cost.
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(1800))))
    }
}

extension WidgetBrand {
    /// Rings of sound leaving the icon, as in Settings.
    static let app = WidgetBrand(name: "Audio Doctor", tint: Color(red: 0.13, green: 0.62, blue: 0.80)) { c, size in
        for (i, r) in [20.0, 34, 50, 68, 88].enumerated() {
            let ring = Path(ellipseIn: CGRect(x: size.width - 23 - r, y: 23 - r, width: 2 * r, height: 2 * r))
            c.stroke(ring, with: .color(.teal.opacity(0.9 - 0.14 * Double(i))), lineWidth: 1.6)
        }
    }
}

struct SoundView: View {
    let family: WidgetFamily
    let entry: SoundEntry

    var body: some View {
        Group {
            if let s = entry.state {
                VStack(alignment: .leading, spacing: family == .systemSmall ? 7 : 8) {
                    WidgetHead(word: s.word, color: s.level == 2 ? .red : s.level == 1 ? .orange : s.healing ? .green : .secondary, at: nil)
                    if family == .systemSmall { small(s) } else { wide(s) }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "headphones").font(.system(size: 24)).foregroundStyle(.tertiary)
                    Text("Audio Doctor is not running").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .widget(of: .app)
    }

    private func small(_ s: SoundState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let o = s.output {
                HStack(spacing: 7) {
                    dial(o.symbol, s.volume, 34)
                    Text(o.name).font(.system(size: 12, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.85)
                }
            }
            if let i = s.input {
                HStack(spacing: 5) {
                    Image(systemName: i.symbol).font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 34)
                    // Without a button there is room for the whole name.
                    Text(i.name).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(s.output?.next == nil ? 2 : 1)
                }
            }
            Spacer(minLength: 0)
            HStack {
                if let n = s.output?.next { WidgetButton(intent: NextOutput(), symbol: "arrow.right", says: "Move sound to \(n)", title: n); Spacer(minLength: 0) }
                else { WidgetFoot(cost: entry.cost) }
            }
        }
    }

    private func wide(_ s: SoundState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                side("Sound", s.output, s.volume) { WidgetButton(intent: NextOutput(), symbol: "arrow.right", says: "Move sound to \($0)", title: $0) }
                side("Mic", s.input, nil) { WidgetButton(intent: NextMic(), symbol: "arrow.right", says: "Use the microphone \($0)", title: $0) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if s.healing { WidgetButton(intent: PauseHealing(), symbol: "pause.fill", says: "Pause healing", title: "Pause healing") }
                else { WidgetButton(intent: ResumeHealing(), symbol: "cross.case.fill", says: "Resume healing", title: "Resume healing") }
                WidgetFoot(cost: entry.cost)
            }
        }
    }

    private func side<B: View>(_ title: String, _ d: SoundState.Side?, _ volume: Double?, @ViewBuilder _ button: (String) -> B) -> some View {
        HStack(alignment: .top, spacing: 7) {
            dial(d?.symbol ?? "questionmark", volume, 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(d?.name ?? "No \(title.lowercased())").font(.system(size: 11.5, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(d?.why ?? "Nothing is selected").font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(d?.next == nil ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if let n = d?.next { button(n).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The device, in a ring that is as full as the volume.
    private func dial(_ symbol: String, _ volume: Double?, _ side: CGFloat) -> some View {
        let tint = LinearGradient(colors: [Color(red: 0.13, green: 0.72, blue: 0.68), Color(red: 0.25, green: 0.36, blue: 0.94)], startPoint: .topLeading, endPoint: .bottomTrailing)
        return ZStack {
            Circle().fill(tint.opacity(0.22))
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 3)
            if let volume { Circle().trim(from: 0, to: volume).stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
            Image(systemName: symbol).font(.system(size: side * 0.38, weight: .medium))
        }
        .padding(1.5).frame(width: side, height: side)
    }
}

struct Sized: View {
    @Environment(\.widgetFamily) private var family
    let entry: SoundEntry
    var body: some View { SoundView(family: family, entry: entry) }
}

struct SoundWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "\(app).sound", provider: SoundProvider()) { Sized(entry: $0) }
            .configurationDisplayName("Sound")
            .description("Where sound goes and comes from, and a button to move it on.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#if !WIDGET_PREVIEW
@main
struct AudioWidgets: WidgetBundle {
    var body: some Widget { SoundWidget() }
}
#endif
