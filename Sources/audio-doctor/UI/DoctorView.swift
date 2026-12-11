import ClaudeMacKit
import SwiftUI

/// The Doctor window. Five compact tabs that size to their content: what is
/// happening now, your preference order, device visibility, recent activity,
/// and settings.
struct DoctorView: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    @State private var tab: Tab = .overview

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", priority = "Priority", devices = "Devices", activity = "Activity", settings = "Settings"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 440)
            .padding(.top, Theme.m).padding(.bottom, Theme.m)

            ScrollView {
                Group {
                    switch tab {
                    case .overview: OverviewTab(model: model, tester: tester)
                    case .priority: PriorityTab(model: model)
                    case .devices: DevicesTab(model: model)
                    case .activity: ActivityTab(model: model)
                    case .settings: SettingsTab(model: model)
                    }
                }
                .padding(.horizontal, Theme.l).padding(.bottom, Theme.l)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        // The window's backdrop is the system's translucent material; the
        // cards on it stay near-solid so their text reads on any wallpaper.
        .background(VisualEffect(material: .underWindowBackground).ignoresSafeArea())
        .frame(minWidth: 600, idealWidth: 660, minHeight: 420, idealHeight: 620)
    }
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
                        .frame(width: 44, height: 44)
                    Image(systemName: checking ? "questionmark" : worst == .ok ? "checkmark" : worst == .bad ? "xmark" : "exclamationmark")
                        .font(.system(size: 19, weight: .bold)).foregroundStyle(checking ? Color.secondary : Color.white)
                }
                .hint(checking ? nil : worst > .ok ? model.findings.first(where: { $0.severity == worst })?.title : "Audio looks healthy")
                Text(checking ? "Checking" : issues == 0 ? (worst == .ok ? "Healthy" : "Working") : issues == 1 ? "1 issue" : "\(issues) issues")
                    .font(Theme.title(20))
                Text(model.observeOnly ? "Observe only" : model.isHealing ? "Auto-heal on" : "Auto-heal off")
                    .font(Theme.small).foregroundStyle(model.isHealing ? Color.secondary : Color.orange)
                if model.slowRead && !model.readStuck {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Reading devices").font(Theme.small).foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(width: 130, alignment: .leading)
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
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(device?.isInCallMode == true ? AnyShapeStyle(Color.red) : device == nil ? AnyShapeStyle(Theme.well) : AnyShapeStyle(Theme.brand))
                Image(systemName: device?.symbol ?? "questionmark").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(device == nil ? Color.secondary : Color.white)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(direction.label.uppercased()).sectionLabel()
                    if let device { FormatBadge(device: device) }
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.orange).hint("Pinned by you")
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
            Text("Waiting for microphone permission").font(.system(size: 10)).foregroundStyle(.secondary)
        } else if tester.mode == .recording || tester.mode == .playing {
            TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                let left = max(0, Int((tester.phaseEnds?.timeIntervalSince(tl.date) ?? 0).rounded(.up)))
                Text("\(tester.mode == .recording ? "Recording" : "Playing back"), \(left) s left")
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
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
                .font(.system(size: 9.5)).foregroundStyle(.tertiary))) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Speakers: \(output?.name ?? (model.hasRead ? "none" : "checking"))").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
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
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mic: \(input?.name ?? (model.hasRead ? "none" : "checking"))").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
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
                    LevelMeter(level: tester.level, peak: tester.peak).frame(height: 7)
                    if input?.transport.isBluetooth == true {
                        Text("Testing a headset mic puts the headset in call mode while the test runs.")
                            .font(.system(size: 9.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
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
        HStack(spacing: 10) {
            ear("L", lit: mode == .tone(.left) || mode == .tone(.both)).hint("Left ear")
            ear("R", lit: mode == .tone(.right) || mode == .tone(.both)).hint("Right ear")
            Text("You should hear the lower note only on the left and the higher one only on the right. Either in both ears means mono.")
                .font(.system(size: 9.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ear(_ s: String, lit: Bool) -> some View {
        Text(s).font(.system(size: 10, weight: .bold))
            .frame(width: 20, height: 20)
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
        VStack(alignment: .leading, spacing: 10) {
            Text("First connected device wins. Drag or use the arrows to reorder. Unplugged devices stay listed for when they return.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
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
                HStack(spacing: 6) {
                    Text("Removed \(r.ref.name)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Button("Undo") {
                        var list = refs
                        list.insert(r.ref, at: min(r.index, list.count))
                        model.settings.setOrder(direction, list)
                        removed = nil
                    }
                    .buttonStyle(.link).font(.system(size: 10.5))
                }
                .transition(.opacity)
            }
            if direction == .input, model.settings.avoidCallMode {
                Text("While a Bluetooth headset plays, its own mic drops to last so it stays in stereo.")
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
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
        HStack(spacing: 6) {
            Text("\(index + 1)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary).frame(width: 12)
                .hint("Number \(index + 1) on your list")
            Circle().fill(connected ? Color.green : Color.secondary.opacity(0.3)).frame(width: 6, height: 6)
                .hint(connected ? "Connected" : "Not connected")
            Text(name).font(.system(size: 12, weight: inUse ? .semibold : .regular))
                .foregroundStyle(connected && !hidden ? .primary : .secondary).lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
                .hint(name)
            if hidden {
                Image(systemName: "eye.slash").font(.system(size: 9)).foregroundStyle(.orange)
                    .hint("Hidden, so never chosen")
            }
            Spacer(minLength: 2)
            // Status and controls share one fixed slot and crossfade, so the name never reflows on hover.
            ZStack(alignment: .trailing) {
                Group {
                    if let note {
                        Text(note).foregroundStyle(.orange).hint(noteHelp)
                    } else if inUse {
                        Text("IN USE").font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.teal.opacity(0.2)))
                            .foregroundStyle(Theme.teal)
                    } else if !connected {
                        Text("offline").foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 9.5)).lineLimit(1)
                .opacity(hover ? 0 : 1)
                HStack(spacing: 0) {
                    IconButton(symbol: "arrow.up", label: "Move \(name) up", help: canMoveUp ? "Move up" : "Already first",
                               size: 9, action: moveUp).disabled(!canMoveUp)
                    IconButton(symbol: "arrow.down", label: "Move \(name) down", help: canMoveDown ? "Move down" : "Already last",
                               size: 9, action: moveDown).disabled(!canMoveDown)
                    IconButton(symbol: "xmark", label: "Remove \(name) from list", help: "Remove from list",
                               size: 9, action: remove)
                }
                .opacity(hover ? 1 : 0)
                .allowsHitTesting(hover)
            }
            .frame(width: 66, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

// MARK: Devices

struct DevicesTab: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hidden devices stay connected but are left out of menus and never chosen automatically.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                ForEach(Direction.allCases, id: \.self) { d in
                    Card(title: d.label) {
                        VStack(spacing: 6) {
                            ForEach(model.snapshot.devices(d)) { dev in deviceRow(dev) }
                        }
                    }
                }
            }
            let ghosts = model.settings.hidden.filter { ref in !model.snapshot.devices.contains(where: ref.matches) }
            if !ghosts.isEmpty {
                HStack(spacing: 6) {
                    Text("Hidden, not connected:").font(.system(size: 10.5)).foregroundStyle(.secondary)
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
        return HStack(spacing: 8) {
            Image(systemName: d.symbol).frame(width: 18).foregroundStyle(hidden ? .tertiary : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.name).font(.system(size: 12)).lineLimit(1).foregroundStyle(hidden ? .secondary : .primary)
                    .hint("\(d.name)\nUID: \(d.uid)")
                HStack(spacing: 5) {
                    if model.snapshot.current(d.direction)?.id == d.id {
                        Text("IN USE").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.accentColor)
                    }
                    Text("\(d.transport.label) · \(d.formatLabel)").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .hint("\(d.transport.label), \(d.formatLabel)")
                }
            }
            Spacer()
            Button {
                model.setHidden(d, !hidden)
            } label: {
                Label(hidden ? "Hidden" : "Shown", systemImage: hidden ? "eye.slash" : "eye")
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 70)
                    .padding(.vertical, 3)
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
        VStack(alignment: .leading, spacing: 12) {
            Card(title: "Last 10 minutes", trailing: AnyView(
                Text("hover to scrub").font(.system(size: 10)).foregroundStyle(.tertiary))) {
                ActivityTimeline(history: model.history, minutes: 10)
            }
            Card(title: "Events", trailing: AnyView(HStack(spacing: 6) {
                Button(copied == "log" ? "Copied" : "Copy log") { copy(model.log.map(line).joined(separator: "\n"), "log") }
                    .controlSize(.small)
                Button(copied == "diag" ? "Copied" : "Copy diagnosis") { copy(model.diagnosisReport(), "diag") }
                    .controlSize(.small)
                    .hint("Copy devices, findings and the log as text")
            })) {
                HStack(spacing: 4) {
                    Text("Kept in memory for this session. The full history is in").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Button("activity.log") { NSWorkspace.shared.activateFileViewerSelecting([DoctorModel.logURL]) }
                        .buttonStyle(.link).font(.system(size: 10))
                        .hint("Show activity.log in Finder")
                }
                FlowLayout {
                    ForEach(LogEntry.Kind.allCases, id: \.self) { k in
                        filterChip(k)
                    }
                }
                let entries = model.log.filter { shown.contains($0.kind) }
                if entries.isEmpty {
                    Text("Nothing yet").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(entries) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(stamp(e.at)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary)
                            Image(systemName: e.kind.symbol).font(.system(size: e.kind == .info ? 5 : 10))
                                .foregroundStyle(color(e.kind)).frame(width: 14)
                            Text(e.text).font(.system(size: 11.5)).textSelection(.enabled)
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
            HStack(spacing: 4) {
                Image(systemName: k.symbol).font(.system(size: 8.5))
                Text(k.label)
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 7).padding(.vertical, 3)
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

// MARK: Settings

struct SettingsTab: View {
    @ObservedObject var model: DoctorModel
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card(title: "Behaviour") {
                VStack(alignment: .leading, spacing: 10) {
                    toggle("Auto-heal", "Keep output and mic on the first connected device in your lists.",
                           $model.settings.enabled, disabled: model.observeOnly)
                    if model.observeOnly {
                        Text("Launched with --observe, so nothing is changed this session.")
                            .font(.system(size: 10.5)).foregroundStyle(.orange)
                    }
                    toggle("Keep headsets in stereo", "While a Bluetooth headset plays, use a different mic so it never drops to call quality.",
                           $model.settings.avoidCallMode)
                    toggle("Unstick call mode", "After a call ends, if the headset stays in call mode with nothing recording anywhere, reconnect it (up to twice an hour).",
                           $model.settings.autoRestoreStereo)
                    toggle("Pin devices I pick in Control Center", "A device you choose yourself is kept until it disconnects.",
                           $model.settings.respectManualSwitches)
                    toggle("Alert sounds follow output", "Send system alert sounds to the same device as everything else.",
                           $model.settings.alertsFollowOutput)
                    toggle("Show in Dock and app switcher", "While this window is open. macOS shows the two together.",
                           Binding(get: { DockPresence.showsInSwitcher }, set: { DockPresence.showsInSwitcher = $0 }))
                    toggle("Launch at login", "Start Audio Doctor when you log in.",
                           Binding(get: { model.loginState != .off }, set: { model.setLaunchAtLogin($0) }))
                    if model.loginState == .needsApproval {
                        HStack(spacing: 6) {
                            Text("macOS needs you to allow it in Login Items.").font(.system(size: 10.5)).foregroundStyle(.orange)
                            ActionButton(action: .openLink(.loginItems), primary: true) { SystemLink.loginItems.open() }
                        }
                    }
                    if let err = model.loginError {
                        Text(err).font(.system(size: 10.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Card(title: "System") {
                FlowLayout {
                    ForEach(SystemLink.shortcuts) { link in
                        ChipButton(title: link.title, symbol: link.symbol, tint: .primary) { link.open() }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Reset preferences", role: .destructive) { confirmReset = true }
                    .controlSize(.small)
                    .confirmationDialog("Reset Audio Doctor's preferences?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { model.settings = .defaults }
                    } message: {
                        Text("Your device order, hidden devices and behaviour switches go back to the defaults.")
                    }
            }
        }
    }

    private func toggle(_ title: String, _ detail: String, _ binding: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            // A hidden label leaves the switch with no name for VoiceOver, so name it here.
            Toggle(title, isOn: binding).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityLabel(title)
                .accessibilityHint(detail)
        }
        .disabled(disabled)
    }
}
