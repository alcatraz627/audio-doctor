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

    private var at: String { fixed ?? place.id }
    private var state: String {
        guard model.hasRead else { return "Checking" }
        if let f = model.findings.first(where: { $0.severity == Diagnosis.worst(model.findings) && $0.severity != .info }) { return f.title }
        return model.settings.enabled ? "Sound is where you want it" : "Healing is off"
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsKit.TopBar(Self.facts, state: state, tabs: Self.tabs, settings: Self.settings,
                               place: fixed.map(Binding.constant) ?? $place.id, look: $looks.look, size: $looks.size,
                               icon: { LiveMark(model: model) }, back: { SoundRings(model: model) })
            content(at).id(at).transition(.opacity)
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

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.m) {
            if model.readStuck {
                Banner(symbol: "exclamationmark.triangle", text: DoctorModel.stuckReadAdvice, tint: .orange)
            }
            HeroCard(model: model)
            let notes = model.findings.filter { $0.id != "ok" }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: Theme.m) {
                    ForEach(notes) { f in
                        FindingRow(finding: f, compact: false) { model.perform($0) }
                    }
                }
                .card(padding: Theme.l)
            }
            Card(title: "Routing", trailing: AnyView(
                Text("mic  →  app  →  speaker").font(Theme.small).foregroundStyle(.tertiary))) {
                RouteGraph(snapshot: model.snapshot, settings: model.settings)
            }
            TestCard(model: model, tester: tester)
        }
    }
}

/// The top of the Overview: overall health on the left, the two devices in
/// use on the right, each with the reason it's the one in use.
struct HeroCard: View {
    @ObservedObject var model: DoctorModel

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
                }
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
            VStack(spacing: Theme.s) {
                ForEach(Direction.allCases, id: \.self) { d in
                    DeviceSummary(direction: d, device: model.snapshot.current(d), why: model.explanations[d] ?? "",
                                  pinned: model.overrides[d] != nil, checking: checking)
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

    var body: some View {
        HStack(alignment: .top, spacing: Theme.m) {
            ZStack {
                RoundedRectangle(cornerRadius: 9.pt, style: .continuous)
                    .fill(device?.isInCallMode == true ? AnyShapeStyle(Color.red) : device == nil ? AnyShapeStyle(Theme.well) : AnyShapeStyle(Theme.brand))
                Image(systemName: device?.symbol ?? "questionmark").font(.system(size: 14.pt, weight: .semibold))
                    .foregroundStyle(device == nil ? Color.secondary : Color.white)
            }
            .frame(width: 34.pt, height: 34.pt)
            VStack(alignment: .leading, spacing: 2.pt) {
                HStack(spacing: 6.pt) {
                    Text(direction.label.uppercased()).sectionLabel()
                    if let device { FormatBadge(device: device) }
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 8.pt)).foregroundStyle(.orange).hint("Pinned by you")
                    }
                }
                Text(device?.name ?? (checking ? "Checking" : "None")).font(Theme.title(13)).lineLimit(1)
                    .hint(device?.name)
                Text(why).font(Theme.small).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.s)
        .background(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.well.opacity(0.6)))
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
                    HStack(spacing: 6.pt) {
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
        .animation(.easeOut(duration: 0.15), value: tester.mode)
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
        Text(s).font(.system(size: 10.pt, weight: .bold))
            .frame(width: 20.pt, height: 20.pt)
            .background(Circle().fill(lit ? Color.accentColor : Color.secondary.opacity(0.15)))
            .foregroundStyle(lit ? Color.white : Color.secondary)
            .scaleEffect(lit ? 1.15 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: lit)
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
    static let rowH: CGFloat = 30

    private var refs: [DeviceRef] { model.settings.order(direction) }

    var body: some View {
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
            .frame(height: CGFloat(max(refs.count, 1)) * Self.rowH + 4)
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
            note = "skipped: keeps \(out.name) in stereo"
            noteHelp = "Its mic is skipped so the headset stays in stereo"
        }
        return PriorityRow(index: i, name: ref.name, connected: live != nil, inUse: isCurrent, hidden: hidden, note: note,
                           noteHelp: noteHelp,
                           canMoveUp: i > 0, canMoveDown: i < refs.count - 1,
                           moveUp: { move(i, by: -1) }, moveDown: { move(i, by: 1) }, remove: { remove(i) })
            .frame(height: Self.rowH - 4)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
    }

    private var addMenu: some View {
        let listed = Set(refs.map(\.name))
        let live = model.snapshot.devices(direction).filter { !listed.contains($0.name) && !model.isHidden($0) }
        let paired = Bluetooth.pairedNames().filter { n in !listed.contains(n) && !live.contains { $0.name == n } }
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
        withAnimation(.easeOut(duration: 0.15)) { model.settings.setOrder(direction, r) }
    }

    private func remove(_ i: Int) {
        var r = refs
        let gone = r.remove(at: i)
        withAnimation(.easeOut(duration: 0.15)) {
            model.settings.setOrder(direction, r)
            removed = (gone, i)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if removed?.ref == gone { withAnimation { removed = nil } }
        }
    }

    private func append(_ ref: DeviceRef) {
        model.settings.setOrder(direction, refs + [ref])
    }
}

/// One entry in a preference list. Reorder and remove controls appear on
/// hover so the device name keeps the full width the rest of the time.
struct PriorityRow: View {
    let index: Int
    let name: String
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

    var body: some View {
        HStack(spacing: 6.pt) {
            Text("\(index + 1)").font(.system(size: 10.pt).monospacedDigit()).foregroundStyle(.tertiary).frame(width: 12.pt)
                .hint("Number \(index + 1) on your list")
            Circle().fill(connected ? Color.green : Color.secondary.opacity(0.3)).frame(width: 6.pt, height: 6.pt)
                .hint(connected ? "Connected" : "Not connected")
            Text(name).font(.system(size: 12.pt, weight: inUse ? .semibold : .regular))
                .foregroundStyle(connected && !hidden ? .primary : .secondary).lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
                .hint(name)
            if hidden {
                Image(systemName: "eye.slash").font(.system(size: 9.pt)).foregroundStyle(.orange)
                    .hint("Hidden, so never chosen")
            }
            Spacer(minLength: 2.pt)
            // Status and controls share one fixed slot and crossfade, so the name never reflows on hover.
            ZStack(alignment: .trailing) {
                Group {
                    if let note {
                        Text(note).foregroundStyle(.orange).hint(noteHelp)
                    } else if inUse {
                        Text("IN USE").font(.system(size: 8.pt, weight: .bold))
                            .padding(.horizontal, 5.pt).padding(.vertical, 2.pt)
                            .background(Capsule().fill(Theme.teal.opacity(0.2)))
                            .foregroundStyle(Theme.teal)
                    } else if !connected {
                        Text("offline").foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 9.5.pt)).lineLimit(1)
                .opacity(hover ? 0 : 1)
                HStack(spacing: 0) {
                    IconButton(symbol: "arrow.up", label: "Move \(name) up", help: canMoveUp ? "Move up" : "Already first",
                               size: 9.pt, action: moveUp).disabled(!canMoveUp)
                    IconButton(symbol: "arrow.down", label: "Move \(name) down", help: canMoveDown ? "Move down" : "Already last",
                               size: 9.pt, action: moveDown).disabled(!canMoveDown)
                    IconButton(symbol: "xmark", label: "Remove \(name) from list", help: "Remove from list",
                               size: 9.pt, action: remove)
                }
                .opacity(hover ? 1 : 0)
                .allowsHitTesting(hover)
            }
            .frame(width: 66.pt, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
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
                        VStack(spacing: 6.pt) {
                            ForEach(model.snapshot.devices(d)) { dev in deviceRow(dev) }
                        }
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

    private func deviceRow(_ d: DeviceInfo) -> some View {
        let hidden = model.isHidden(d)
        return HStack(spacing: 8.pt) {
            Image(systemName: d.symbol).frame(width: 18.pt).foregroundStyle(hidden ? .tertiary : .secondary)
            VStack(alignment: .leading, spacing: 1.pt) {
                Text(d.name).font(.system(size: 12.pt)).lineLimit(1).foregroundStyle(hidden ? .secondary : .primary)
                    .hint("\(d.name)\nUID: \(d.uid)")
                HStack(spacing: 5.pt) {
                    if model.snapshot.current(d.direction)?.id == d.id {
                        Text("IN USE").font(.system(size: 8.pt, weight: .bold)).foregroundStyle(Color.accentColor)
                    }
                    Text("\(d.transport.label) · \(d.formatLabel)").font(.system(size: 9.5.pt)).foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .hint("\(d.transport.label), \(d.formatLabel)")
                }
            }
            Spacer()
            Button {
                model.setHidden(d, !hidden)
            } label: {
                Label(hidden ? "Hidden" : "Shown", systemImage: hidden ? "eye.slash" : "eye")
                    .font(.system(size: 10.5.pt, weight: .medium))
                    .frame(width: 70.pt)
                    .padding(.vertical, 3.pt)
                    .background(Capsule().fill(hidden ? Color.orange.opacity(0.15) : Color.secondary.opacity(0.1)))
                    .foregroundStyle(hidden ? Color.orange : Color.primary)
            }
            .buttonStyle(.plain)
            .hint(hidden ? "Show in menus" : "Hide from menus, never picked")
        }
    }
}

// MARK: Activity

struct ActivityTab: View {
    @ObservedObject var model: DoctorModel
    @State private var shown = Set(LogEntry.Kind.allCases)

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12.pt) {
            Card(title: "Last 10 minutes", trailing: AnyView(
                Text("hover to scrub").font(.system(size: 10.pt)).foregroundStyle(.tertiary))) {
                ActivityTimeline(history: model.history, minutes: 10)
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
                    Text("Nothing yet").font(.system(size: 11.pt)).foregroundStyle(.secondary)
                }
                LazyVStack(alignment: .leading, spacing: 5.pt) {
                    ForEach(entries) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 8.pt) {
                            Text(stamp(e.at)).font(.system(size: 10.5.pt, design: .monospaced)).foregroundStyle(.tertiary)
                            Image(systemName: e.kind.symbol).font(.system(size: e.kind == .info ? 5 : 10))
                                .foregroundStyle(color(e.kind)).frame(width: 14.pt)
                            Text(e.text).font(.system(size: 11.5.pt)).textSelection(.enabled)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: entries.map(\.id))
            }
        }
    }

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
            .background(Capsule().fill(on && count > 0 ? color(k).opacity(0.18) : Color.secondary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(on ? color(k).opacity(count > 0 ? 0.5 : 0.2) : Color.secondary.opacity(0.15)))
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .opacity(count == 0 ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .hint(on ? "Hide \(k.label.lowercased())" : "Show \(k.label.lowercased())")
    }

    private func color(_ k: LogEntry.Kind) -> Color {
        switch k {
        case .healed: return .green
        case .warning: return .orange
        case .quality: return .red
        case .route: return .accentColor
        case .app: return .purple
        case .device: return .teal
        case .info: return .secondary
        }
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
