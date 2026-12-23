import AppKit
import ClaudeMacKit
import SwiftUI

/// The theme and the text size the owner chose, for every surface of the app.
@MainActor
final class LookStore: ObservableObject {
    static let shared = LookStore()
    @Published var look: SettingsKit.Look {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: "look"); look.apply() }
    }
    @Published var size: SettingsKit.Size {
        willSet { TextSize.factor = TextSize.of(newValue) }   // before the views are drawn again
        didSet { UserDefaults.standard.set(size.rawValue, forKey: "textSize") }
    }

    private init() {
        let d = UserDefaults.standard
        look = d.string(forKey: "look").flatMap(SettingsKit.Look.init) ?? .system
        size = d.string(forKey: "textSize").flatMap(SettingsKit.Size.init) ?? .medium
        TextSize.factor = TextSize.of(size)
    }
}

/// How much larger or smaller everything is drawn. `12.pt` is 12 points at medium.
enum TextSize {
    static var factor: CGFloat = 1
    static func of(_ s: SettingsKit.Size) -> CGFloat { s.text() }
}
extension Int { var pt: CGFloat { CGFloat(self) * TextSize.factor } }
extension Double { var pt: CGFloat { CGFloat(self) * TextSize.factor } }

/// Draws its content again from the start when the size changes, since every
/// measurement is read while drawing.
struct Scaled<Content: View>: View {
    @ObservedObject private var store = LookStore.shared
    @ViewBuilder var content: () -> Content
    var body: some View { content().id(store.size).environment(\.settingsKitScale, TextSize.factor) }
}

/// The app's icon with a light that says how the sound is: green for well,
/// orange or red for the worst thing found.
struct LiveMark: View {
    @ObservedObject var model: DoctorModel
    var body: some View {
        GeometryReader { g in
            let d = g.size.width * 0.24, worst = Diagnosis.worst(model.findings)
            Image(nsImage: IconArt.appIconImage()).resizable()
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(!model.hasRead ? .gray : worst == .bad ? .red : worst == .warn ? .orange : .green)
                        .frame(width: d, height: d)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: d * 0.16))
                        .offset(x: -g.size.width * 0.04, y: -g.size.width * 0.04)   // the icon's tile sits inside a margin
                }
        }
        .accessibilityHidden(true)
    }
}

/// A page whose preview stays put while the controls scroll under it.
private struct PageBody<Preview: View, Content: View>: View {
    @ViewBuilder var preview: Preview
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            preview.padding(.horizontal, 20.pt).padding(.top, Theme.m)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.m) { content }
                    .padding(.horizontal, 20.pt).padding(.vertical, Theme.m)
            }
        }
    }
}

struct HealingPage: View {
    @ObservedObject var model: DoctorModel
    var body: some View {
        PageBody {
            VStack(alignment: .leading, spacing: Theme.s) {
                RouteGraph(snapshot: model.snapshot, settings: model.settings, compact: true)
                ForEach(Direction.allCases, id: \.self) { d in
                    if let why = model.explanations[d] {
                        Label(why, systemImage: d == .output ? "speaker.wave.2.fill" : "mic.fill")
                            .font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(Theme.m).frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SettingsKit.Surface())
        } content: {
            Card {
                VStack(alignment: .leading, spacing: 10.pt) {
                    SettingToggle("Auto-heal", "Keep output and mic on the first connected device in your lists.",
                                  "cross.case", $model.settings.enabled).disabled(model.observeOnly).setting("heal")
                    if model.observeOnly {
                        Text("Launched with --observe, so nothing is changed this session.")
                            .font(Theme.small).foregroundStyle(Theme.amber)
                    }
                    SettingToggle("Prefer another mic for stereo",
                                  "While a Bluetooth headset plays, its own mic is used only when no other mic on your list is connected.",
                                  "headphones", $model.settings.avoidCallMode).setting("stereo")
                    SettingToggle("Unstick call mode",
                                  "After a call ends, if the headset stays in call mode with nothing recording anywhere, reconnect it (up to twice an hour).",
                                  "phone.down", $model.settings.autoRestoreStereo).setting("call")
                    SettingToggle("Pin devices I pick in Control Center", "A device you choose yourself is kept until it disconnects.",
                                  "pin", $model.settings.respectManualSwitches).setting("pin")
                    SettingToggle("Alert sounds follow output", "Send system alert sounds to the same device as everything else.",
                                  "bell", $model.settings.alertsFollowOutput).setting("alerts")
                }
            }
        }
    }
}

struct GeneralPage: View {
    @ObservedObject var model: DoctorModel
    @AppStorage(DockPresence.switcherKey) private var inSwitcher = DockPresence.switcherDefault
    @State private var confirmReset = false
    var body: some View {
        PageBody { EmptyView() } content: {
            Card {
                VStack(alignment: .leading, spacing: 10.pt) {
                    SettingToggle("Launch at login", "Start Audio Doctor when you log in.", "power",
                                  Binding(get: { model.loginState != .off }, set: { model.setLaunchAtLogin($0) })).setting("login")
                    if model.loginState == .needsApproval {
                        HStack(spacing: 6.pt) {
                            Text("macOS needs you to allow it in Login Items.").font(Theme.small).foregroundStyle(Theme.amber)
                            ActionButton(action: .openLink(.loginItems), primary: true) { SystemLink.loginItems.open() }
                        }
                    }
                    if let err = model.loginError {
                        Text(err).font(Theme.small).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
                    }
                    SettingToggle("Show in Dock and app switcher", "While a window is open. macOS shows the two together.", "dock.rectangle",
                                  Binding(get: { inSwitcher }, set: { inSwitcher = $0; DockPresence.apply() })).setting("dock")
                }
            }
            Card(title: "System") {
                FlowLayout {
                    ForEach(SystemLink.shortcuts) { link in
                        ChipButton(title: link.title, symbol: link.symbol, tint: .primary) { link.open() }
                    }
                }
            }
            .setting("system")
            Card(title: "Reset") {
                HStack(spacing: Theme.m) {
                    SettingLabel(title: "Reset preferences",
                                 detail: "Your device lists, hidden devices and healing switches. Startup, Dock and look stay.",
                                 symbol: "arrow.counterclockwise")
                    Spacer()
                    ChipButton(title: "Reset", symbol: "arrow.counterclockwise", tint: .red) { confirmReset = true }
                    .confirmationDialog("Reset Audio Doctor's preferences?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { model.settings = .defaults }
                    } message: {
                        Text("Your device lists, hidden devices and healing switches go back to the defaults.")
                    }
                }
            }
            .setting("reset")
        }
    }
}

struct LookPage: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject private var looks = LookStore.shared
    var body: some View {
        PageBody {
            // The real hover card, so a change shows on what it changes.
            HoverCard(model: model)
                .frame(maxWidth: .infinity).padding(.vertical, Theme.m)
                .modifier(SettingsKit.Surface())
        } content: {
            Card {
                VStack(spacing: 10.pt) {
                    row("Theme", "System follows the Mac.", "circle.lefthalf.filled") { SettingsKit.LookPicker($looks.look) }.setting("theme")
                    row("Text size", "The panel, the hover card and this window.", "textformat.size") { SettingsKit.SizePicker($looks.size) }.setting("size")
                }
            }
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, _ symbol: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: Theme.m) {
            SettingLabel(title: title, detail: detail, symbol: symbol)
            Spacer()
            control()
        }
    }
}

private struct SettingLabel: View {
    let title: String, detail: String, symbol: String
    var body: some View {
        HStack(spacing: 10.pt) {
            Image(systemName: symbol).font(.system(size: 13.pt)).foregroundStyle(.secondary).frame(width: 20.pt)
            VStack(alignment: .leading, spacing: 1.pt) {
                Text(title).font(.system(size: 12.pt, weight: .medium))
                Text(detail).font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SettingToggle: View {
    let title: String, detail: String, symbol: String
    @Binding var on: Bool
    init(_ title: String, _ detail: String, _ symbol: String, _ on: Binding<Bool>) {
        (self.title, self.detail, self.symbol) = (title, detail, symbol)
        _on = on
    }
    var body: some View {
        HStack(spacing: Theme.m) {
            SettingLabel(title: title, detail: detail, symbol: symbol)
            Spacer()
            // A hidden label leaves the switch with no name for VoiceOver, so name it here.
            Toggle(title, isOn: $on).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityLabel(title).accessibilityHint(detail)
        }
    }
}
