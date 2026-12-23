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
        .init("stereo", "Prefer another mic for stereo", page: "healing", words: "keep headsets bluetooth airpods call quality mic"),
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
        .animation(Motion.fast, value: at)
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
        case "activity":
            // The picture stays while its events scroll. A window too short for both scrolls as a whole.
            GeometryReader { g in
                ScrollView {
                    ActivityTab(model: model).padding(.horizontal, 20.pt).padding(.bottom, Theme.l).padding(.top, Theme.s)
                        .frame(height: max(g.size.height, ActivityTab.least(model.history)), alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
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
                 .init("Log", "text.alignleft", DoctorModel.logURL.path),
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
            FindingCard(model: model, findings: notes, compact: false)
            ToastLine(model: model, findings: notes)
            let words = pointed.flatMap { GraphLayout(model.snapshot, settings: model.settings, compact: false).words(for: $0) }
            Card(title: "Routing", trailing: AnyView(
                Text(words ?? "mic  →  app  →  speaker").font(Theme.small).lineLimit(1)
                    .foregroundStyle(words == nil ? Theme.quiet : .primary))) {
                RouteGraph(snapshot: model.snapshot, settings: model.settings, pointed: $pointed)
            }
            TestCard(model: model, tester: tester)
        }
        .animation(Motion.slow, value: model.findings.map(\.id))
        .animation(Motion.slow, value: model.toast)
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
                Text(checking ? "Checking" : Diagnosis.headline(model.findings))
                    .font(Theme.title(20)).lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                Text(model.observeOnly ? "Observe only" : model.isHealing ? "Auto-heal on" : "Auto-heal off")
                    .font(Theme.small).foregroundStyle(model.isHealing ? Color.secondary : Theme.amber)
                if model.slowRead && !model.readStuck {
                    HStack(spacing: 5.pt) {
                        ProgressView().controlSize(.mini)
                        Text("Reading devices").font(Theme.small).foregroundStyle(Theme.quiet)
                    }
                }
            }
            .frame(width: 130.pt, alignment: .leading)
            .animation(Motion.slow, value: worst)
            VStack(spacing: Theme.s) {
                ForEach(Direction.allCases, id: \.self) { d in
                    let device = model.snapshot.current(d)
                    let node = device.map { (d == .output ? "spk-" : "mic-") + $0.id }
                    DeviceSummary(direction: d, device: device, call: device.flatMap(model.snapshot.callState), why: model.explanations[d] ?? "",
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
    let call: AudioSnapshot.CallState?
    let why: String
    let pinned: Bool
    var checking = false
    var volume: Float?
    var lit = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.m) {
            DeviceTile(symbol: device?.symbol ?? "questionmark", inUse: device != nil, call: call,
                       here: device != nil, side: 36.pt)
                .scaleEffect(lit && !Motion.still ? 1.06 : 1)
            VStack(alignment: .leading, spacing: 2.pt) {
                HStack(spacing: 6.pt) {
                    Text(direction.label.uppercased()).sectionLabel()
                    if let device { FormatBadge(device: device, call: call) }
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
            .strokeBorder(call?.color ?? Theme.teal, lineWidth: 1).opacity(lit ? 0.7 : 0))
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
            Text("Auto-heal holds still during a test").font(Theme.small).foregroundStyle(Theme.quiet))) {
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
                            .font(Theme.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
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
                .font(Theme.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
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
            Text("First connected device wins. Drag a row or use its arrows. Unplugged devices stay listed for when they return.")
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
    static var rowH: CGFloat { 38.pt }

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
                    Label("Nothing on this list", systemImage: "list.number").font(.system(size: 11.pt)).foregroundStyle(Theme.quiet)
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
                Text("While a Bluetooth headset plays, its own mic drops to last.")
                    .font(Theme.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @State private var removed: (ref: DeviceRef, index: Int)?
    @State private var pairedNames: [String] = []

    private func row(_ i: Int, _ ref: DeviceRef) -> some View {
        let live = model.snapshot.devices(direction).first(where: ref.matches)
        let isCurrent = live != nil && model.snapshot.current(direction)?.id == live?.id
        let hidden = live.map(model.isHidden) ?? model.settings.hidden.contains { $0.name == ref.name && ($0.direction ?? direction) == direction }
        let matches = model.settings.matchCount(ref, in: model.snapshot.devices, direction)
        let notes = [matches > 1 ? "\(matches) devices match" : nil, live.flatMap(model.standing)].compactMap { $0 }
        return PriorityRow(index: i, name: ref.name, symbol: ref.symbol(direction, live: live), call: live.flatMap(model.snapshot.callState),
                           connected: live != nil, inUse: isCurrent, hidden: hidden, note: notes.isEmpty ? nil : notes.joined(separator: " · "),
                           last: refs.count - 1, move: { move(i, to: $0) }, remove: { remove(i) })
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

    private func move(_ i: Int, to j: Int) {
        var r = refs
        guard r.indices.contains(i), r.indices.contains(j) else { return }
        r.insert(r.remove(at: i), at: j)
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

/// One entry in a preference list. The one in use is lit, and what is not connected
/// steps back. The grip says the row can be dragged. Its arrows and menu have a place
/// of their own at the end, faint until the pointer is on the row, so they cover nothing.
struct PriorityRow: View {
    let index: Int
    let name: String
    let symbol: String
    var call: AudioSnapshot.CallState?
    let connected: Bool
    let inUse: Bool
    let hidden: Bool
    /// Why it is or isn't the one in use, when its place on the list doesn't say.
    var note: String?
    /// The place of the last row.
    let last: Int
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var hover = false

    init(index: Int, name: String, symbol: String, call: AudioSnapshot.CallState? = nil, connected: Bool, inUse: Bool, hidden: Bool,
         note: String? = nil, last: Int, move: @escaping (Int) -> Void, remove: @escaping () -> Void, hover: Bool = false) {
        (self.index, self.name, self.symbol, self.call) = (index, name, symbol, call)
        (self.connected, self.inUse, self.hidden, self.note) = (connected, inUse, hidden, note)
        (self.last, self.move, self.remove) = (last, move, remove)
        _hover = State(initialValue: hover)
    }

    private var tint: Color { call?.color ?? Theme.teal }
    private var ink: Color { call?.ink ?? Theme.tealInk }

    /// Whether it is in use or away, and what there is to add.
    private var state: String? {
        let parts = [inUse ? "In use" : connected ? nil : "Offline", note].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 6.pt) {
            Image(systemName: "line.3.horizontal").font(.system(size: 8.5.pt)).foregroundStyle(hover ? Theme.quiet : Theme.quiet.opacity(0.6))
                .frame(width: 10.pt).hint("Drag to reorder")
            Text("\(index + 1)").font(.system(size: 11.pt, weight: inUse ? .bold : .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(inUse ? ink : Theme.quiet).frame(minWidth: 9.pt)
                .hint("Number \(index + 1) on your list")
            DeviceTile(symbol: symbol, inUse: inUse, call: inUse ? call : nil, here: connected, side: 22.pt)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(connected ? Color.green : Color.secondary).frame(width: 6.pt, height: 6.pt)
                        .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1))
                        .offset(x: 2, y: 2)
                }
                .hint(connected ? "Connected" : "Not connected")
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4.pt) {
                    Text(name).font(.system(size: 12.pt, weight: inUse ? .semibold : .regular))
                        .foregroundStyle(connected && !hidden ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.85)
                        .hint(name)
                    if hidden {
                        Image(systemName: "eye.slash").font(.system(size: 9.pt)).foregroundStyle(.orange)
                            .hint("Hidden, so never chosen")
                    }
                }
                if let state { Text(state).font(Theme.small).foregroundStyle(inUse ? ink : note == nil ? Theme.quiet : Theme.amber).lineLimit(1) }
            }
            Spacer(minLength: 2.pt)
            controls
        }
        .padding(.horizontal, 5.pt)
        .frame(maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
            if inUse { shape.fill(tint.opacity(hover ? 0.2 : 0.12)) } else { shape.fill(Theme.well.opacity(hover ? 1 : 0)) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu { menu }
        .animation(Motion.fast, value: hover)
        .animation(Motion.slow, value: inUse)
    }

    /// Up and down, and a menu for what is rare. Removing is in the menu, away from the arrows.
    private var controls: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                arrow("chevron.up", "Move \(name) up", index > 0 ? "Move up" : "Already first", by: -1).disabled(index == 0)
                arrow("chevron.down", "Move \(name) down", index < last ? "Move down" : "Already last", by: 1).disabled(index == last)
            }
            Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 10.pt, weight: .semibold)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 18.pt)
                .accessibilityLabel("More for \(name)")
                .hint("More")
        }
        // Faint until wanted, and never gone: what can't be seen can't be pressed, tabbed to or read out.
        .opacity(hover ? 1 : 0.3)
    }

    private func arrow(_ symbol: String, _ label: String, _ help: String, by step: Int) -> some View {
        Button { move(index + step) } label: {
            Image(systemName: symbol).font(.system(size: 9.pt, weight: .bold)).frame(width: 18.pt, height: 17.pt).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(depth: 0.88))
        .accessibilityLabel(label)
        .hint(help)
    }

    @ViewBuilder private var menu: some View {
        Button("Move to top") { move(0) }.disabled(index == 0)
        Button("Move to bottom") { move(last) }.disabled(index == last)
        Divider()
        Button("Remove from list", role: .destructive, action: remove)
    }
}

// MARK: Devices

struct DevicesTab: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10.pt) {
            Text("Hidden devices stay connected but are left out of menus and never chosen automatically. The bar shows how much of what an ear can hear, up to 20 kHz, the format carries.")
                .font(.system(size: 11.pt)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12.pt) {
                ForEach(Direction.allCases, id: \.self) { d in
                    Card(title: d.label) {
                        VStack(spacing: 4.pt) {
                            ForEach(model.snapshot.devices(d)) { dev in
                                let inUse = model.snapshot.current(d)?.id == dev.id
                                DeviceRow(device: dev, call: model.snapshot.callState(dev), hidden: model.isHidden(dev), inUse: inUse,
                                          rank: model.settings.rank(of: dev), why: inUse ? model.explanations[d] : model.standing(dev),
                                          users: model.snapshot.users(of: dev), add: { model.perform(.addToList(dev)) }) { model.setHidden(dev, $0) }
                                    .transition(.opacity)
                            }
                            if model.snapshot.devices(d).isEmpty {
                                Label(d == .output ? "Nothing to play on" : "No mic", systemImage: d == .output ? "speaker.slash" : "mic.slash")
                                    .font(.system(size: 11.pt)).foregroundStyle(Theme.quiet)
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
                            ChipButton(title: ref.label, symbol: "eye.slash", help: "Unhide \(ref.label)") {
                                model.settings.hidden.removeAll { $0 == ref }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One connected device: its place on your list and why it is or isn't in use, what
/// it is, how much of what you can hear it carries, which apps are on it, and
/// whether it is offered.
struct DeviceRow: View {
    let device: DeviceInfo
    let call: AudioSnapshot.CallState?
    let hidden: Bool
    let inUse: Bool
    /// Its place on your list, from 0, or nil when it is not on it.
    let rank: Int?
    let why: String?
    let users: [ClientInfo]
    let add: () -> Void
    let hide: (Bool) -> Void
    @State private var hover = false

    init(device: DeviceInfo, call: AudioSnapshot.CallState? = nil, hidden: Bool, inUse: Bool, rank: Int?, why: String? = nil, users: [ClientInfo],
         hover: Bool = false, add: @escaping () -> Void = {}, hide: @escaping (Bool) -> Void) {
        (self.device, self.call, self.hidden, self.inUse, self.rank, self.why) = (device, call, hidden, inUse, rank, why)
        (self.users, self.add, self.hide) = (users, add, hide)
        _hover = State(initialValue: hover)
    }

    /// The highest pitch this format can carry, out of the 20 kHz an ear can hear.
    private var top: Double { min(Levels.highHz, device.sampleRate / 2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2.pt) {
            HStack(spacing: 9.pt) {
                DeviceTile(symbol: device.symbol, inUse: inUse, call: call, here: !hidden, side: 28.pt)
                VStack(alignment: .leading, spacing: 1.pt) {
                    HStack(spacing: 5.pt) {
                        Text(device.name).font(.system(size: 12.pt, weight: inUse ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                            .foregroundStyle(hidden ? .secondary : .primary)
                            .hint("\(device.name)\nUID: \(device.uid)")
                        ForEach(users.prefix(2)) { u in
                            if let icon = AppIcon.image(for: u) {
                                Image(nsImage: icon).resizable().frame(width: 13.pt, height: 13.pt).hint(u.name)
                            }
                        }
                    }
                    Text(place).foregroundStyle(inUse ? tint : Theme.quiet).lineLimit(1)
                }
                .opacity(hidden && !hover ? 0.7 : 1)
                Spacer(minLength: 0)
                visibility
            }
            VStack(alignment: .leading, spacing: 2.pt) {
                if let why { Text(why).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 6.pt) {
                    Text("\(device.transport.label) · \(device.formatLabel)").foregroundStyle(call?.ink ?? Theme.quiet).fixedSize()
                    Spacer(minLength: 0)
                    if top > 0 { Text("to \(Levels.khz(top)) kHz").foregroundStyle(Theme.quiet).monospacedDigit().fixedSize() }
                }
                Capsule().fill(Theme.well)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(call.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(Theme.brand))
                                .frame(width: g.size.width * CGFloat(top / Levels.highHz))
                                .opacity(hidden ? 0.3 : hover ? 1 : 0.65)
                        }
                    }
                    .frame(height: 3.pt)
                    .hint("What the format carries, up to 20 kHz")
                    .accessibilityHidden(true)
                if rank == nil, !hidden {
                    ChipButton(title: "Add to Priority", symbol: "plus", tint: .primary, action: add).padding(.top, 4.pt)
                }
            }
            .opacity(hidden && !hover ? 0.7 : 1)
            .padding(.leading, 37.pt)
        }
        .font(Theme.small)
        .padding(.vertical, 5.pt)
        .wash(hover, reach: 7.pt)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .animation(Motion.slow, value: hidden)
    }

    private var tint: Color { call?.ink ?? Theme.tealInk }

    /// Whether it is in use, and its place on your list.
    private var place: String {
        let number = rank.map { "Number \($0 + 1)" }
        if inUse { return ["In use", number?.lowercased()].compactMap { $0 }.joined(separator: " · ") }
        return hidden ? "Never chosen" : number.map { $0 + " on your list" } ?? "Not on your list"
    }

    private var visibility: some View {
        Button { hide(!hidden) } label: {
            HStack(spacing: 4.pt) {
                Image(systemName: hidden ? "eye.slash" : "eye").contentTransition(.symbolEffect(.replace))
                Text(hidden ? "Hidden" : "Shown")
            }
            .font(.system(size: 10.5.pt, weight: .medium))
            .frame(width: 66.pt)
            .padding(.vertical, 3.5.pt)
            .background(Capsule().fill(hidden ? Color.orange.opacity(hover ? 0.24 : 0.15) : Color.secondary.opacity(hover ? 0.2 : 0.1)))
            .foregroundStyle(hidden ? Theme.amber : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .hint(hidden ? "Show in menus" : "Hide from menus, never picked")
    }
}

// MARK: Activity

/// Which kinds of event are shown. None picked means all of them, so one press on a
/// kind leaves it alone on the screen, and more presses add others.
struct EventFilter: Equatable {
    private(set) var only: Set<LogEntry.Kind> = []

    var isAll: Bool { only.isEmpty }
    func shows(_ k: LogEntry.Kind) -> Bool { only.isEmpty || only.contains(k) }
    mutating func press(_ k: LogEntry.Kind) { only.formSymmetricDifference([k]) }
    mutating func hide(_ k: LogEntry.Kind) {
        only = (only.isEmpty ? Set(LogEntry.Kind.allCases) : only).subtracting([k])
    }
    mutating func showAll() { only = [] }
}

struct ActivityTab: View {
    @ObservedObject var model: DoctorModel
    @State private var filter = EventFilter()
    /// The event under the pointer, which the timeline marks.
    @State private var pointed: UUID?
    /// The moment under the pointer on the timeline, which the events answer.
    @State private var scrub: Date?
    private let posed: CGFloat?

    /// `pointer` and `row` are for a picture: a place on the timeline, or an event, with the pointer on it.
    init(model: DoctorModel, pointer: CGFloat? = nil, row: Int? = nil, filter: EventFilter = EventFilter()) {
        self.model = model
        _filter = State(initialValue: filter)
        posed = pointer
        if let row, model.log.indices.contains(row) { _pointed = State(initialValue: model.log[row].id) }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// The least height that leaves room for a few events under the picture.
    static func least(_ history: [HistorySample]) -> CGFloat {
        let apps = Set(history.flatMap { $0.playing + $0.recording }).count
        return (390 + 24 * min(apps, 6)).pt
    }

    var body: some View {
        // One list for the dots, the rows and the copy, so none of them shows what another hides.
        let entries = model.log.filter { filter.shows($0.kind) }
        VStack(alignment: .leading, spacing: 12.pt) {
            Card(title: "Last 10 minutes", trailing: AnyView(
                Text("a dot is an event below").font(Theme.small).foregroundStyle(Theme.quiet))) {
                ActivityTimeline(history: model.history, events: entries, minutes: 10,
                                 mark: pointed.flatMap { id in entries.first { $0.id == id }?.at }, pointer: posed) { scrub = $0 }
            }
            Card(title: "Events", trailing: AnyView(HStack(spacing: 6.pt) {
                if !filter.isAll { copyButton("Copy shown") { entries.map(line).joined(separator: "\n") } }
                copyButton("Copy all") { model.log.map(line).joined(separator: "\n") }
                copyButton("Copy diagnosis", help: "Devices, findings and the log as text") { model.diagnosisReport() }
            })) {
                FlowLayout {
                    allChip
                    ForEach(LogEntry.Kind.allCases, id: \.self) { k in
                        filterChip(k)
                    }
                }
                if entries.isEmpty {
                    Label(filter.isAll ? "Nothing yet" : "None of this kind", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11.pt)).foregroundStyle(Theme.quiet)
                        .frame(maxWidth: .infinity, minHeight: 60.pt)
                } else {
                    rows(entries)
                }
                HStack(spacing: 4.pt) {
                    Text("This session only. The full history is in").font(Theme.small).foregroundStyle(Theme.quiet)
                    Button(DoctorModel.logURL.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([DoctorModel.logURL]) }
                        .buttonStyle(.link).font(Theme.small)
                        .hint("Show \(DoctorModel.logURL.lastPathComponent) in Finder")
                }
            }
        }
    }

    /// The events, which scroll by themselves. A moment picked on the timeline brings its events into view.
    private func rows(_ entries: [LogEntry]) -> some View {
        ScrollViewReader { list in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1.pt) {
                    ForEach(entries) { e in
                        EventRow(entry: e, stamp: stamp(e.at), lit: pointed == e.id || near(e)) { inside in
                            if inside { pointed = e.id } else if pointed == e.id { pointed = nil }
                        }
                        .transition(Motion.still ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 6.pt)
                .animation(Motion.move, value: entries.map(\.id))
            }
            .padding(.horizontal, -6.pt)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: entries.first(where: near)?.id) { _, id in
                if let id { withAnimation(Motion.fast) { list.scrollTo(id) } }
            }
        }
    }

    /// Within fifteen seconds of the moment picked on the timeline.
    private func near(_ e: LogEntry) -> Bool { scrub.map { abs($0.timeIntervalSince(e.at)) < 15 } ?? false }

    private var allChip: some View {
        chip("All", "line.3.horizontal.decrease", count: model.log.count, on: filter.isAll, tint: .accentColor) { filter.showAll() }
            .hint("Every kind of event")
    }

    private func filterChip(_ k: LogEntry.Kind) -> some View {
        let count = model.log.filter { $0.kind == k }.count, on = !filter.isAll && filter.shows(k)
        return chip(k.label, k.symbol, count: count, on: on, tint: k.color) { filter.press(k) }
            .contextMenu { Button("Hide \(k.label)") { filter.hide(k) } }
            .hint(on ? "Leave out" : filter.isAll ? "Show only these" : "Show these too")
    }

    private func chip(_ title: String, _ symbol: String, count: Int, on: Bool, tint: Color, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            HStack(spacing: 4.pt) {
                Image(systemName: symbol).font(.system(size: 9.pt)).foregroundStyle(on || count > 0 ? tint : Theme.quiet)
                Text(title)
                Text("\(count)").monospacedDigit().foregroundStyle(Theme.quiet)
            }
            .font(.system(size: 10.5.pt, weight: .medium))
            .padding(.horizontal, 7.pt).padding(.vertical, 3.pt)
            .background(Capsule().fill(on ? tint.opacity(0.2) : Color.secondary.opacity(0.08)))
            .overlay(Capsule().strokeBorder(on ? tint.opacity(0.6) : .clear))
            .foregroundStyle(on || count > 0 ? Color.primary : Theme.quiet)
            .animation(Motion.fast, value: on)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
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

    private func copyButton(_ title: String, help: String? = nil, _ text: @escaping () -> String) -> some View {
        ChipButton(title: copied == title ? "Copied" : title, symbol: copied == title ? "checkmark" : "doc.on.doc", tint: .primary, help: help) {
            copy(text(), title)
        }
    }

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
            Text(stamp).font(.system(size: 10.5.pt, design: .monospaced)).foregroundStyle(lit ? .primary : Theme.quiet)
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
