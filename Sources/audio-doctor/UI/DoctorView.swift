import ClaudeMacKit
import SwiftUI

/// Where the window is: a tab, or a page of its Settings tab.
@MainActor
final class WindowPlace: ObservableObject {
    static let shared = WindowPlace()
    @Published var id: String { didSet { UserDefaults.standard.set(id, forKey: "windowPlace") } }
    private init() {
        let kept = UserDefaults.standard.string(forKey: "windowPlace") ?? ""
        id = (DoctorView.tabs + DoctorView.settings).contains { $0.id == kept } ? kept : "overview"
    }
    /// The page of Settings that was open last.
    func openSettings() {
        if !DoctorView.settings.contains(where: { $0.id == id }) { id = SettingsKit.settingsPage(in: DoctorView.settings) }
    }
}

/// The app's one window: the banner, then its tabs. What is happening now, the
/// order you prefer, which devices show, what happened lately, Settings and About.
struct DoctorView: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    @ObservedObject private var place = WindowPlace.shared
    @ObservedObject private var looks = LookStore.shared
    /// One place whatever is open, for a picture.
    var fixed: String?

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", priority = "Priority", devices = "Devices", activity = "Activity"
        var id: Self { self }
        var page: SettingsKit.Page {
            switch self {
            case .overview: return .init("overview", rawValue, "waveform", .teal)
            case .priority: return .init("priority", rawValue, "list.number", .blue)
            case .devices:  return .init("devices", rawValue, "hifispeaker.2", .purple)
            case .activity: return .init("activity", rawValue, "clock.arrow.circlepath", .orange)
            }
        }
    }
    static let tabs = Tab.allCases.map(\.page) + [.init("about", "About", "info.circle", .indigo)]
    static let settings: [SettingsKit.Page] = [
        .init("healing", "Healing", "cross.case.fill", Color(red: 0.13, green: 0.66, blue: 0.62)),
        .init("general", "General", "gearshape.fill", .gray),
        .init("look", "Look", "paintbrush.fill", .blue),
    ]
    /// Every setting by name. The row with the same id is lit when the search is on it.
    static let search = SettingsKit.Search([
        .init("heal", "Auto-heal", page: "healing", words: "fix switch back keep device automatic"),
        .init("stereo", "Keep headsets in stereo", page: "healing", words: "bluetooth airpods call quality mic"),
        .init("call", "Unstick call mode", page: "healing", words: "bluetooth reconnect headset hfp"),
        .init("pin", "Pin devices I pick in Control Center", page: "healing", words: "manual choose keep"),
        .init("alerts", "Alert sounds follow output", page: "healing", words: "system beep"),
        .init("login", "Launch at login", page: "general", words: "startup open start"),
        .init("dock", "Show in Dock and app switcher", page: "general", words: "cmd tab icon"),
        .init("system", "System", page: "general", words: "bluetooth sound privacy macos settings links"),
        .init("reset", "Reset preferences", page: "general", words: "defaults restore clear"),
        .init("theme", "Theme", page: "look", words: "dark light appearance"),
        .init("size", "Text size", page: "look", words: "larger smaller zoom scale"),
    ], pages: settings, kept: "settings.search")

    private var at: String { fixed ?? place.id }
    private var state: String {
        guard model.hasRead else { return "Checking" }
        if let f = model.findings.first(where: { $0.severity == Diagnosis.worst(model.findings) && $0.severity != .info }) { return f.title }
        return model.settings.enabled ? "Sound is where you want it" : "Healing is off"
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsKit.TopBar(Self.facts, state: state, tabs: Self.tabs, settings: Self.settings,
                               place: fixed.map(Binding.constant) ?? $place.id, look: $looks.look, size: $looks.size, search: Self.search,
                               icon: { LiveMark(model: model) }, back: { SoundRings(model: model) })
            content(at).id(at).transition(.opacity).finds(Self.search)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.14), value: at)
        .ignoresSafeArea(.container, edges: .top)
        // The window's backdrop is the system's translucent material; the
        // cards on it stay near-solid so their text reads on any wallpaper.
        .background(VisualEffect(material: .underWindowBackground).ignoresSafeArea())
        .frame(minWidth: 620.pt, idealWidth: 680.pt, minHeight: 460.pt, idealHeight: 640.pt)
    }

    @ViewBuilder private func content(_ id: String) -> some View {
        switch id {
        case "priority": scroll { PriorityTab(model: model) }
        case "devices": scroll { DevicesTab(model: model) }
        case "activity": scroll { ActivityTab(model: model) }
        case "healing": HealingPage(model: model)
        case "general": GeneralPage(model: model)
        case "look": LookPage(model: model)
        case "about":
            // The rings are in the banner just above.
            SettingsKit.About(Self.facts, icon: { LiveMark(model: model) }, back: { Color.clear },
                              checker: { SettingsKit.UpdateButton(Self.facts) })
        default: scroll { OverviewTab(model: model, tester: tester) }
        }
    }

    private func scroll<C: View>(@ViewBuilder _ tab: () -> C) -> some View {
        ScrollView {
            tab().padding(.horizontal, 20.pt).padding(.bottom, Theme.l).padding(.top, Theme.s)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    static let facts = SettingsKit.Facts(
        name: "Audio Doctor", line: "Sound on the device you want",
        version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
        repo: URL(string: "https://github.com/alcatraz627/audio-doctor")!,
        places: [.init("App", "app", Bundle.main.bundlePath),
                 .init("Log", "text.alignleft", "~/Library/Logs/Audio Doctor/activity.log"),
                 .init("Settings", "gearshape", "~/Library/Preferences/\(Bundle.main.bundleIdentifier ?? "dev.audio-doctor.menubar").plist")])
}

/// A titled card, the building block of every tab.
struct Card<Content: View>: View {
    var title: String?
    var trailing: AnyView?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            if title != nil || trailing != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let title { Text(title).font(Theme.title(13)) }
                    Spacer()
                    trailing
                }
            }
            content
        }
        .card(padding: Theme.l)
    }
}

// MARK: Overview

struct OverviewTab: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    /// The box of the route under the pointer, here or in the card above it.
    @State private var pointed: String?

    init(model: DoctorModel, tester: AudioTester, pointed: String? = nil) {
        self.model = model
        self.tester = tester
        _pointed = State(initialValue: pointed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            if model.readStuck {
                Banner(symbol: "exclamationmark.triangle", text: DoctorModel.stuckReadAdvice, tint: .orange)
            }
            HeroCard(model: model, pointed: $pointed)
            let notes = model.findings.filter { $0.id != "ok" }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: Theme.m) {
                    ForEach(notes) { f in
                        FindingRow(finding: f, compact: false) { model.perform($0) }
                    }
                }
                .card(padding: Theme.l)
            }
            let words = pointed.flatMap { GraphLayout(model.snapshot, settings: model.settings, compact: false).words(for: $0) }
            Card(title: "Routing", trailing: AnyView(
                Text(words ?? "mic  →  app  →  speaker").font(Theme.small).lineLimit(1)
                    .foregroundStyle(words == nil ? .tertiary : .primary))) {
                RouteGraph(snapshot: model.snapshot, settings: model.settings, pointed: $pointed)
            }
            TestCard(model: model, tester: tester)
        }
        .animation(Motion.slow, value: model.findings.map(\.id))
    }
}

/// The top of the Overview: overall health on the left, the two devices in
/// use on the right, each with the reason it's the one in use.
struct HeroCard: View {
    @ObservedObject var model: DoctorModel
    @Binding var pointed: String?
    @State private var beat = 0

    var body: some View {
        let worst = Diagnosis.worst(model.findings)
        let issues = model.findings.filter { $0.severity >= .warn }.count
        let checking = !model.hasRead
        HStack(alignment: .center, spacing: Theme.l) {
            VStack(alignment: .leading, spacing: Theme.s) {
                ZStack {
                    Circle().fill(checking ? AnyShapeStyle(Theme.well)
                                  : worst == .ok ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(worst.color.gradient))
                        .frame(width: 44.pt, height: 44.pt)
                    Image(systemName: checking ? "questionmark" : worst == .ok ? "checkmark" : worst == .bad ? "xmark" : "exclamationmark")
                        .font(.system(size: 19.pt, weight: .bold)).foregroundStyle(checking ? Color.secondary : Color.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .shadow(color: checking ? .clear : (worst == .ok ? Theme.teal : worst.color).opacity(0.45), radius: 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The trace runs out of the state to the edge of the column.
                .overlay(alignment: .trailing) {
                    if !checking {
                        PulseTrace(severity: worst, beat: beat).frame(width: 74.pt, height: 34.pt).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .onHover { if $0 { beat += 1 } }
                .hint(checking ? nil : worst > .ok ? model.findings.first(where: { $0.severity == worst })?.title : "Audio looks healthy")
                Text(checking ? "Checking" : issues == 0 ? (worst == .ok ? "Healthy" : "Working") : issues == 1 ? "1 issue" : "\(issues) issues")
                    .font(Theme.title(20))
                Text(model.observeOnly ? "Observe only" : model.isHealing ? "Auto-heal on" : "Auto-heal off")
                    .font(Theme.small).foregroundStyle(model.isHealing ? Color.secondary : Color.orange)
                if model.slowRead && !model.readStuck {
                    HStack(spacing: 5.pt) {
                        ProgressView().controlSize(.mini)
                        Text("Reading devices").font(Theme.small).foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(width: 130.pt, alignment: .leading)
            .animation(Motion.slow, value: worst)
            VStack(spacing: Theme.s) {
                ForEach(Direction.allCases, id: \.self) { d in
                    let device = model.snapshot.current(d)
                    let node = device.map { (d == .output ? "spk-" : "mic-") + $0.id }
                    DeviceSummary(direction: d, device: device, why: model.explanations[d] ?? "",
                                  pinned: model.overrides[d] != nil, checking: checking,
                                  volume: d == .output && model.outputVolumeSettable && !model.outputMuted ? model.outputVolume : nil,
                                  lit: node != nil && pointed == node)
                        // The same device lights up in the route below.
                        .onHover { inside in
                            if inside { pointed = node } else if pointed == node { pointed = nil }
                        }
                }
            }
        }
        .card(padding: Theme.l)
    }
}

/// One device in use: icon, name, format and why it's the one.
struct DeviceSummary: View {
    let direction: Direction
    let device: DeviceInfo?
    let why: String
    let pinned: Bool
    var checking = false
    var volume: Float?
    var lit = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.m) {
            DeviceTile(symbol: device?.symbol ?? "questionmark", inUse: device != nil, callMode: device?.isInCallMode == true,
                       here: device != nil, side: 36.pt)
                .scaleEffect(lit && !Motion.still ? 1.06 : 1)
            VStack(alignment: .leading, spacing: 2.pt) {
                HStack(spacing: 6.pt) {
                    Text(direction.label.uppercased()).sectionLabel()
                    if let device { FormatBadge(device: device) }
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 8.pt)).foregroundStyle(.orange).hint("Pinned by you")
                    }
                    Spacer(minLength: 0)
                    if let volume {
                        Image(systemName: "speaker.wave.3.fill", variableValue: Double(volume)).font(.system(size: 9.pt))
                        Text("\(Int((volume * 100).rounded()))%").font(Theme.mono)
                    }
                }
                .foregroundStyle(.secondary)
                Text(device?.name ?? (checking ? "Checking" : "None")).font(Theme.title(13)).lineLimit(1)
                    .id(device?.id)
                    .transition(Motion.still ? .opacity : .push(from: .bottom))
                    .hint(device?.name)
                Text(why).font(Theme.small).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .clipped()
        }
        .padding(Theme.s)
        .background(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.well.opacity(lit ? 1 : 0.6)))
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            .strokeBorder(device?.isInCallMode == true ? Color.red : Theme.teal, lineWidth: 1).opacity(lit ? 0.7 : 0))
        .contentShape(Rectangle())
        .animation(Motion.fast, value: lit)
        .animation(Motion.slow, value: device?.id)
    }
}

/// Hands-on tests: a stereo chime, a mic meter, and an echo test.
struct TestCard: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    private var output: DeviceInfo? { model.snapshot.current(.output) }
    private var input: DeviceInfo? { model.snapshot.current(.input) }

    /// One line under the mic chips saying what a wait is for and how long is left.
    @ViewBuilder private var micStatus: some View {
        if tester.waitingForMic != nil {
            Text("Waiting for microphone permission").font(.system(size: 10.pt)).foregroundStyle(.secondary)
        } else if tester.mode == .recording || tester.mode == .playing {
            TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                let left = max(0, Int((tester.phaseEnds?.timeIntervalSince(tl.date) ?? 0).rounded(.up)))
                Text("\(tester.mode == .recording ? "Recording" : "Playing back"), \(left) s left")
                    .font(.system(size: 10.pt).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    /// Why every chip is locked right now, or nil when they are free.
    private var lockReason: String? {
        if tester.waitingForMic != nil { return "Waiting for microphone permission" }
        if tester.isBusy && tester.mode != .meter { return "Waiting for the running test to finish" }
        return nil
    }

    var body: some View {
        Card(title: "Test", trailing: AnyView(
            Text("tests use the devices shown here; auto-heal holds still while one runs")
                .font(.system(size: 9.5.pt)).foregroundStyle(.tertiary))) {
            HStack(alignment: .top, spacing: 16.pt) {
                VStack(alignment: .leading, spacing: 6.pt) {
                    Text("Speakers: \(output?.name ?? (model.hasRead ? "none" : "checking"))").font(.system(size: 11.pt)).foregroundStyle(.secondary).lineLimit(1)
                    FlowLayout(spacing: 6.pt, lineSpacing: 6.pt) {
                        let both = tester.checkingStereo
                        let left = !both && tester.mode == .tone(.left)
                        let right = !both && tester.mode == .tone(.right)
                        ChipButton(title: "Left → Right", symbol: "headphones", tint: .primary,
                                   help: both ? "Playing now" : lockReason ?? "Play a low note left, then a high note right",
                                   busy: both) { if !both { tester.stereoCheck() } }
                            .disabled(lockReason != nil && !both)
                        ChipButton(title: "Left", symbol: "l.circle",
                                   help: left ? "Playing now" : lockReason ?? "Play a note in the left ear only",
                                   busy: left) { if !left { tester.playTone(.left) } }
                            .disabled(lockReason != nil && !left)
                        ChipButton(title: "Right", symbol: "r.circle",
                                   help: right ? "Playing now" : lockReason ?? "Play a note in the right ear only",
                                   busy: right) { if !right { tester.playTone(.right) } }
                            .disabled(lockReason != nil && !right)
                    }
                    EarIndicator(mode: tester.mode)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6.pt) {
                    Text("Mic: \(input?.name ?? (model.hasRead ? "none" : "checking"))").font(.system(size: 11.pt)).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6.pt) {
                        let asking = tester.waitingForMic == .meter
                        let echo = tester.waitingForMic == .echo || tester.mode == .recording || tester.mode == .playing
                        if tester.mode == .meter {
                            ChipButton(title: "Stop", symbol: "stop.fill", tint: .red, help: "Stop the mic level") { tester.stop() }
                        } else {
                            ChipButton(title: "Level", symbol: "waveform", tint: .primary,
                                       help: asking ? "Waiting for microphone permission" : lockReason ?? "Show the live mic level",
                                       busy: asking) { if !asking { tester.startMeter() } }
                                .disabled(lockReason != nil && !asking)
                        }
                        ChipButton(title: tester.mode == .recording ? "Recording" : tester.mode == .playing ? "Playing back" : "Echo test",
                                   symbol: "repeat", tint: tester.mode == .recording ? .red : .primary,
                                   help: echo ? "Record 4 seconds, then play it back" : lockReason ?? "Record 4 seconds, then play it back",
                                   busy: echo) { if !echo { tester.echoTest() } }
                            .disabled(lockReason != nil && !echo)
                    }
                    micStatus
                    LevelMeter(level: tester.level, peak: tester.peak).frame(height: 7.pt)
                    if input?.transport.isBluetooth == true {
                        Text("Testing a headset mic puts the headset in call mode while the test runs.")
                            .font(.system(size: 9.5.pt)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            StereoQuestion(model: model, tester: tester)
            TestProblem(tester: tester)
        }
        .animation(Motion.fast, value: tester.mode)
    }
}

/// Two little ears that light up on the side the chime is playing.
struct EarIndicator: View {
    let mode: AudioTester.Mode

    var body: some View {
        HStack(spacing: 10.pt) {
            ear("L", lit: mode == .tone(.left) || mode == .tone(.both)).hint("Left ear")
            ear("R", lit: mode == .tone(.right) || mode == .tone(.both)).hint("Right ear")
            Text("You should hear the lower note only on the left and the higher one only on the right. Either in both ears means mono.")
                .font(.system(size: 9.5.pt)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ear(_ s: String, lit: Bool) -> some View {
        let waves = Image(systemName: s == "L" ? "wave.3.left" : "wave.3.right")
            .font(.system(size: 11.pt, weight: .semibold))
            .foregroundStyle(lit ? AnyShapeStyle(Theme.teal) : AnyShapeStyle(.quaternary))
            .symbolEffect(.variableColor.iterative, isActive: lit && !Motion.still)
        return HStack(spacing: 4.pt) {
            if s == "L" { waves }
            Text(s).font(.system(size: 10.pt, weight: .bold))
                .frame(width: 20.pt, height: 20.pt)
                .background(Circle().fill(lit ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Color.secondary.opacity(0.15))))
                .foregroundStyle(lit ? Color.white : Color.secondary)
                .scaleEffect(lit && !Motion.still ? 1.15 : 1)
            if s == "R" { waves }
        }
        .animation(Motion.move, value: lit)
    }
}

// MARK: Priority

struct PriorityTab: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10.pt) {
            Text("First connected device wins. Drag or use the arrows to reorder. Unplugged devices stay listed for when they return.")
                .font(.system(size: 11.pt)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12.pt) {
                OrderList(model: model, direction: .output)
                OrderList(model: model, direction: .input)
            }
        }
    }
}

struct OrderList: View {
    @ObservedObject var model: DoctorModel
    let direction: Direction
    static var rowH: CGFloat { 32.pt }

    private var refs: [DeviceRef] { model.settings.order(direction) }

    var body: some View {
        list.task { pairedNames = await Bluetooth.pairedNames() }
    }

    private var list: some View {
        Card(title: direction.label, trailing: AnyView(addMenu)) {
            // A List gives drag-to-reorder for free; sizing it to its rows avoids empty filler.
            List {
                ForEach(Array(refs.enumerated()), id: \.element.id) { i, ref in row(i, ref) }
                    .onMove { from, to in
                        var r = refs
                        r.move(fromOffsets: from, toOffset: to)
                        model.settings.setOrder(direction, r)
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .environment(\.defaultMinListRowHeight, 10)
            .frame(height: CGFloat(max(refs.count, 1)) * Self.rowH + 4)
            // A List keeps a margin of its own; the names need that room.
            .padding(.horizontal, -10.pt)
            .overlay {
                if refs.isEmpty {
                    Label("Nothing on this list", systemImage: "list.number").font(.system(size: 11.pt)).foregroundStyle(.tertiary)
                }
            }
            if let r = removed {
                HStack(spacing: 6.pt) {
                    Text("Removed \(r.ref.name)").font(.system(size: 10.5.pt)).foregroundStyle(.secondary)
                    Button("Undo") {
                        var list = refs
                        list.insert(r.ref, at: min(r.index, list.count))
                        model.settings.setOrder(direction, list)
                        removed = nil
                    }
                    .buttonStyle(.link).font(.system(size: 10.5.pt))
                }
                .transition(.opacity)
            }
            if direction == .input, model.settings.avoidCallMode {
                Text("While a Bluetooth headset plays, its own mic drops to last so it stays in stereo.")
                    .font(.system(size: 9.5.pt)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @State private var removed: (ref: DeviceRef, index: Int)?
    @State private var pairedNames: [String] = []

    private func row(_ i: Int, _ ref: DeviceRef) -> some View {
        let live = model.snapshot.devices(direction).first(where: ref.matches)
        let isCurrent = live != nil && model.snapshot.current(direction)?.id == live?.id
        let hidden = live.map(model.isHidden) ?? model.settings.hidden.contains { $0.name == ref.name }
        var note: String?
        var noteHelp: String?
        let matches = model.settings.matchCount(ref, in: model.snapshot.devices, direction)
        if matches > 1 {
            note = "\(matches) devices match"
            noteHelp = "\(matches) connected devices fit this entry"
        } else if direction == .input, model.settings.avoidCallMode, let dev = live,
                  let out = model.snapshot.current(.output), out.transport.isBluetooth, dev.isSameHardware(as: out) {
            note = "skipped for stereo"
            noteHelp = "Its mic is skipped so the headset stays in stereo"
        }
        return PriorityRow(index: i, name: ref.name, symbol: ref.symbol(direction, live: live), callMode: live?.isInCallMode == true, connected: live != nil, inUse: isCurrent, hidden: hidden, note: note,
                           noteHelp: noteHelp,
                           canMoveUp: i > 0, canMoveDown: i < refs.count - 1,
                           moveUp: { move(i, by: -1) }, moveDown: { move(i, by: 1) }, remove: { remove(i) })
            .frame(height: Self.rowH)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
    }

    private var addMenu: some View {
        let listed = Set(refs.map(\.name))
        let live = model.snapshot.devices(direction).filter { !listed.contains($0.name) && !model.isHidden($0) }
        let paired = pairedNames.filter { n in !listed.contains(n) && !live.contains { $0.name == n } }
        return Menu {
            if !live.isEmpty {
                Section("Connected") { ForEach(live) { d in Button(d.name) { append(DeviceRef(d)) } } }
            }
            if !paired.isEmpty {
                Section("Paired Bluetooth") { ForEach(paired, id: \.self) { n in Button(n) { append(DeviceRef(name: n)) } } }
            }
            if live.isEmpty && paired.isEmpty { Text("Nothing else to add") }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Add a device")
        .hint("Add a device")
    }

    private func move(_ i: Int, by delta: Int) {
        var r = refs
        let j = i + delta
        guard r.indices.contains(j) else { return }
        r.swapAt(i, j)
        withAnimation(Motion.move) { model.settings.setOrder(direction, r) }
    }

    private func remove(_ i: Int) {
        var r = refs
        let gone = r.remove(at: i)
        withAnimation(Motion.move) {
            model.settings.setOrder(direction, r)
            removed = (gone, i)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if removed?.ref == gone { withAnimation(Motion.slow) { removed = nil } }
        }
    }

    private func append(_ ref: DeviceRef) {
        model.settings.setOrder(direction, refs + [ref])
    }
}

/// One entry in a preference list. The one in use is lit, and what is not
/// connected steps back. Reorder and remove controls slide over the end of the
/// row under the pointer, so the name keeps its width and never moves.
struct PriorityRow: View {
    let index: Int
    let name: String
    let symbol: String
    var callMode = false
    let connected: Bool
    let inUse: Bool
    let hidden: Bool
    var note: String?
    var noteHelp: String?
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    @State private var hover = false

    init(index: Int, name: String, symbol: String, callMode: Bool = false, connected: Bool, inUse: Bool, hidden: Bool,
         note: String? = nil, noteHelp: String? = nil, canMoveUp: Bool, canMoveDown: Bool, moveUp: @escaping () -> Void,
         moveDown: @escaping () -> Void, remove: @escaping () -> Void, hover: Bool = false) {
        (self.index, self.name, self.symbol, self.callMode) = (index, name, symbol, callMode)
        (self.connected, self.inUse, self.hidden, self.note, self.noteHelp) = (connected, inUse, hidden, note, noteHelp)
        (self.canMoveUp, self.canMoveDown) = (canMoveUp, canMoveDown)
        (self.moveUp, self.moveDown, self.remove) = (moveUp, moveDown, remove)
        _hover = State(initialValue: hover)
    }

    var body: some View {
        HStack(spacing: 7.pt) {
            Text("\(index + 1)").font(.system(size: 10.pt, weight: inUse ? .bold : .regular, design: .rounded).monospacedDigit())
                .foregroundStyle(inUse ? AnyShapeStyle(callMode ? Color.red : Theme.teal) : AnyShapeStyle(.tertiary)).frame(width: 11.pt)
                .hint("Number \(index + 1) on your list")
            DeviceTile(symbol: symbol, inUse: inUse, callMode: callMode && inUse, here: connected, side: 22.pt)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(connected ? Color.green : Color.secondary).frame(width: 6.pt, height: 6.pt)
                        .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1))
                        .offset(x: 2, y: 2)
                }
                .hint(connected ? "Connected" : "Not connected")
            Text(name).font(.system(size: 12.pt, weight: inUse ? .semibold : .regular))
                .foregroundStyle(connected && !hidden ? .primary : .secondary).lineLimit(1)
                .hint(name)
            if hidden {
                Image(systemName: "eye.slash").font(.system(size: 9.pt)).foregroundStyle(.orange)
                    .hint("Hidden, so never chosen")
            }
            Spacer(minLength: 2.pt)
            Group {
                if let note {
                    Text(note).foregroundStyle(.orange).hint(noteHelp)
                } else if inUse {
                    Text("IN USE").font(.system(size: 8.pt, weight: .bold)).foregroundStyle(callMode ? Color.red : Theme.teal)
                } else if !connected {
                    Text("offline").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 9.5.pt)).lineLimit(1)
            .opacity(hover ? 0 : 1)
        }
        .padding(.horizontal, 5.pt)
        .frame(maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            if inUse { shape.fill((callMode ? Color.red : Theme.teal).opacity(hover ? 0.2 : 0.12)) } else { shape.fill(Theme.well.opacity(hover ? 1 : 0)) }
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                IconButton(symbol: "arrow.up", label: "Move \(name) up", help: canMoveUp ? "Move up" : "Already first",
                           size: 9.pt, action: moveUp).disabled(!canMoveUp)
                IconButton(symbol: "arrow.down", label: "Move \(name) down", help: canMoveDown ? "Move down" : "Already last",
                           size: 9.pt, action: moveDown).disabled(!canMoveDown)
                IconButton(symbol: "xmark", label: "Remove \(name) from list", help: "Remove from list",
                           size: 9.pt, action: remove)
            }
            .padding(.horizontal, 3.pt).padding(.vertical, 1.pt)
            .background(Capsule().fill(Theme.surface).shadow(color: .black.opacity(0.15), radius: 2, y: 1))
            .padding(.trailing, 4.pt)
            .offset(x: hover || Motion.still ? 0 : 8.pt)
            .opacity(hover ? 1 : 0)
            .allowsHitTesting(hover)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .animation(Motion.slow, value: inUse)
    }
}

// MARK: Devices

struct DevicesTab: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10.pt) {
            Text("Hidden devices stay connected but are left out of menus and never chosen automatically.")
                .font(.system(size: 11.pt)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12.pt) {
                ForEach(Direction.allCases, id: \.self) { d in
                    Card(title: d.label) {
                        VStack(spacing: 4.pt) {
                            ForEach(model.snapshot.devices(d)) { dev in
                                DeviceRow(device: dev, hidden: model.isHidden(dev), inUse: model.snapshot.current(d)?.id == dev.id,
                                          users: users(of: dev)) { model.setHidden(dev, $0) }
                                    .transition(.opacity)
                            }
                            if model.snapshot.devices(d).isEmpty {
                                Label(d == .output ? "Nothing to play on" : "No mic", systemImage: d == .output ? "speaker.slash" : "mic.slash")
                                    .font(.system(size: 11.pt)).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, minHeight: 60.pt)
                            }
                        }
                        .animation(Motion.move, value: model.snapshot.devices(d).map(\.id))
                    }
                }
            }
            let ghosts = model.settings.hidden.filter { ref in !model.snapshot.devices.contains(where: ref.matches) }
            if !ghosts.isEmpty {
                HStack(spacing: 6.pt) {
                    Text("Hidden, not connected:").font(.system(size: 10.5.pt)).foregroundStyle(.secondary)
                    FlowLayout {
                        ForEach(ghosts) { ref in
                            ChipButton(title: ref.name, symbol: "eye.slash", help: "Unhide \(ref.name)") {
                                model.settings.hidden.removeAll { $0 == ref }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The apps playing to or recording from this device right now.
    private func users(of d: DeviceInfo) -> [ClientInfo] {
        model.snapshot.clients.filter {
            d.direction == .output ? $0.isPlaying && $0.outputDeviceIDs.contains(d.objectID)
                : $0.isRecording && $0.inputDeviceIDs.contains(d.objectID)
        }
    }
}

/// One connected device: what it is, how much of what you can hear it carries,
/// which apps are on it, and whether it is offered.
struct DeviceRow: View {
    let device: DeviceInfo
    let hidden: Bool
    let inUse: Bool
    let users: [ClientInfo]
    let hide: (Bool) -> Void
    @State private var hover = false

    init(device: DeviceInfo, hidden: Bool, inUse: Bool, users: [ClientInfo], hover: Bool = false, hide: @escaping (Bool) -> Void) {
        (self.device, self.hidden, self.inUse, self.users, self.hide) = (device, hidden, inUse, users, hide)
        _hover = State(initialValue: hover)
    }

    /// The highest pitch this format can carry, out of the 20 kHz an ear can hear.
    private var top: Double { min(Levels.highHz, device.sampleRate / 2) }

    var body: some View {
        HStack(spacing: 9.pt) {
            DeviceTile(symbol: device.symbol, inUse: inUse, callMode: device.isInCallMode, here: !hidden, side: 28.pt)
            VStack(alignment: .leading, spacing: 2.pt) {
                HStack(spacing: 5.pt) {
                    Text(device.name).font(.system(size: 12.pt, weight: inUse ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.9)
                        .foregroundStyle(hidden ? .secondary : .primary)
                        .hint("\(device.name)\nUID: \(device.uid)")
                    ForEach(users.prefix(2)) { u in
                        if let icon = AppIcon.image(for: u) {
                            Image(nsImage: icon).resizable().frame(width: 13.pt, height: 13.pt).hint(u.name)
                        }
                    }
                }
                // The line under the name says the format, or, under the pointer, what that means for the ear.
                ZStack(alignment: .leading) {
                    Text("\(device.transport.label) · \(device.formatLabel)").opacity(hover ? 0 : 1)
                    Text(top > 0 ? "carries up to \(Levels.khz(top)) kHz" : "format unknown").opacity(hover ? 1 : 0)
                }
                .font(.system(size: 9.5.pt)).foregroundStyle(device.isInCallMode ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                .lineLimit(1).minimumScaleFactor(0.85)
                Capsule().fill(Theme.well)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(device.isInCallMode ? AnyShapeStyle(Color.red) : AnyShapeStyle(Theme.brand))
                                .frame(width: g.size.width * CGFloat(top / Levels.highHz))
                                .opacity(hidden ? 0.3 : hover ? 1 : 0.65)
                        }
                    }
                    .frame(height: 2.5.pt)
                    .accessibilityHidden(true)
            }
            .opacity(hidden && !hover ? 0.7 : 1)
            Spacer(minLength: 0)
            Button { hide(!hidden) } label: {
                HStack(spacing: 4.pt) {
                    Image(systemName: hidden ? "eye.slash" : "eye").contentTransition(.symbolEffect(.replace))
                    Text(hidden ? "Hidden" : "Shown")
                }
                .font(.system(size: 10.pt, weight: .medium))
                .frame(width: 62.pt)
                .padding(.vertical, 3.5.pt)
                .background(Capsule().fill(hidden ? Color.orange.opacity(hover ? 0.24 : 0.15) : Color.secondary.opacity(hover ? 0.2 : 0.1)))
                .foregroundStyle(hidden ? Color.orange : Color.primary)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .hint(hidden ? "Show in menus" : "Hide from menus, never picked")
        }
        .padding(.vertical, 5.pt)
        .wash(hover, reach: 7.pt)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .animation(Motion.slow, value: hidden)
    }
}

// MARK: Activity

struct ActivityTab: View {
    @ObservedObject var model: DoctorModel
    @State private var shown = Set(LogEntry.Kind.allCases)
    /// The event under the pointer, which the timeline marks.
    @State private var pointed: UUID?
    /// The moment under the pointer on the timeline, which the events answer.
    @State private var scrub: Date?
    private let posed: CGFloat?

    /// `pointer` and `row` are for a picture: a place on the timeline, or an event, with the pointer on it.
    init(model: DoctorModel, pointer: CGFloat? = nil, row: Int? = nil) {
        self.model = model
        posed = pointer
        if let row, model.log.indices.contains(row) { _pointed = State(initialValue: model.log[row].id) }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12.pt) {
            Card(title: "Last 10 minutes", trailing: AnyView(
                Text("a dot is an event below").font(.system(size: 10.pt)).foregroundStyle(.tertiary))) {
                ActivityTimeline(history: model.history, events: model.log, minutes: 10,
                                 mark: pointed.flatMap { id in model.log.first { $0.id == id }?.at }, pointer: posed) { scrub = $0 }
            }
            Card(title: "Events", trailing: AnyView(HStack(spacing: 6.pt) {
                Button(copied == "log" ? "Copied" : "Copy log") { copy(model.log.map(line).joined(separator: "\n"), "log") }
                    .controlSize(.small)
                Button(copied == "diag" ? "Copied" : "Copy diagnosis") { copy(model.diagnosisReport(), "diag") }
                    .controlSize(.small)
                    .hint("Copy devices, findings and the log as text")
            })) {
                HStack(spacing: 4.pt) {
                    Text("Kept in memory for this session. The full history is in").font(.system(size: 10.pt)).foregroundStyle(.tertiary)
                    Button("activity.log") { NSWorkspace.shared.activateFileViewerSelecting([DoctorModel.logURL]) }
                        .buttonStyle(.link).font(.system(size: 10.pt))
                        .hint("Show activity.log in Finder")
                }
                FlowLayout {
                    ForEach(LogEntry.Kind.allCases, id: \.self) { k in
                        filterChip(k)
                    }
                }
                let entries = model.log.filter { shown.contains($0.kind) }
                if entries.isEmpty {
                    Label(shown.isEmpty ? "Every kind is switched off" : "Nothing yet", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11.pt)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 60.pt)
                }
                LazyVStack(alignment: .leading, spacing: 1.pt) {
                    ForEach(entries) { e in
                        EventRow(entry: e, stamp: stamp(e.at), lit: pointed == e.id || near(e)) { inside in
                            if inside { pointed = e.id } else if pointed == e.id { pointed = nil }
                        }
                        .transition(Motion.still ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(Motion.move, value: entries.map(\.id))
            }
        }
    }

    /// Within fifteen seconds of the moment picked on the timeline.
    private func near(_ e: LogEntry) -> Bool { scrub.map { abs($0.timeIntervalSince(e.at)) < 15 } ?? false }

    private func filterChip(_ k: LogEntry.Kind) -> some View {
        let on = shown.contains(k)
        let count = model.log.filter { $0.kind == k }.count
        return Button {
            if on { shown.remove(k) } else { shown.insert(k) }
        } label: {
            HStack(spacing: 4.pt) {
                Image(systemName: k.symbol).font(.system(size: 8.5.pt))
                Text(k.label)
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 10.pt, weight: .medium))
            .padding(.horizontal, 7.pt).padding(.vertical, 3.pt)
            .background(Capsule().fill(on && count > 0 ? k.color.opacity(0.18) : Color.secondary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(on ? k.color.opacity(count > 0 ? 0.5 : 0.2) : Color.secondary.opacity(0.15)))
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .opacity(count == 0 ? 0.55 : 1)
            .animation(Motion.fast, value: on)
        }
        .buttonStyle(PressStyle())
        .hint(on ? "Hide \(k.label.lowercased())" : "Show \(k.label.lowercased())")
    }

    /// Time only for today, with the date for anything older.
    private func stamp(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? Self.time.string(from: d) : Self.dated.string(from: d)
    }

    private static let dated: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d HH:mm"
        return f
    }()

    private func line(_ e: LogEntry) -> String { "\(stamp(e.at))  [\(e.kind.label)] \(e.text)" }

    private func copy(_ text: String, _ which: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = which
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == which { copied = nil } }
    }

    @State private var copied: String?
}

/// One thing that happened: when, what kind, and in words.
private struct EventRow: View {
    let entry: LogEntry
    let stamp: String
    let lit: Bool
    let hover: (Bool) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8.pt) {
            Text(stamp).font(.system(size: 10.5.pt, design: .monospaced)).foregroundStyle(lit ? .secondary : .tertiary)
            Image(systemName: entry.kind.symbol)
                .font(.system(size: entry.kind == .info ? 5.pt : 9.5.pt, weight: .semibold))
                .foregroundStyle(entry.kind.color).frame(width: 14.pt)
            Text(entry.text).font(.system(size: 11.5.pt)).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3.pt)
        .wash(lit, tint: entry.kind.color.opacity(0.14), reach: 6.pt)
        .contentShape(Rectangle())
        .onHover(perform: hover)
    }
}
