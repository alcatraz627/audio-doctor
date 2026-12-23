import SwiftUI

/// The panel that drops from the menu-bar icon on click: the current route
/// at a glance with why it is that way, quick device picks, volume, sound
/// tests, and any fixes.
struct MenuView: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    let levels: LevelMonitor
    let openDoctor: () -> Void
    var openSettings: () -> Void = {}
    /// The most height the screen has for it, or nil for as much as it likes.
    let room: CGFloat?
    /// What the pointer is over, said in the foot line: this panel cannot show tooltips.
    @State private var hint: String

    init(model: DoctorModel, tester: AudioTester, levels: LevelMonitor, hint: String = "", room: CGFloat? = nil,
         openSettings: @escaping () -> Void = {}, openDoctor: @escaping () -> Void) {
        self.model = model
        self.tester = tester
        self.levels = levels
        self.room = room
        self.openDoctor = openDoctor
        self.openSettings = openSettings
        _hint = State(initialValue: hint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            header.padding(.bottom, Theme.xs).padding(.horizontal, Theme.m)
            // On a screen too short for all of it this part scrolls, so the buttons at the foot stay in reach.
            ScrollView { cards.padding(.horizontal, Theme.m) }.scrollBounceBehavior(.basedOnSize)
            Group {
                footer.padding(.top, Theme.xs)
                hintLine
            }
            .padding(.horizontal, Theme.m)
        }
        .padding(.vertical, Theme.m)
        .frame(width: 340.pt)
        .frame(maxHeight: room)
        .environment(\.hintMedium, .line($hint))
        .animation(Motion.slow, value: tester.mode)
        .animation(Motion.slow, value: model.findings.map(\.id))
        .animation(Motion.slow, value: model.toast)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            if model.observeOnly {
                Banner(symbol: "eye", text: "Observe-only: explains, never changes devices.", tint: .orange)
            }
            if model.readStuck {
                Banner(symbol: "exclamationmark.triangle", text: DoctorModel.stuckReadAdvice, tint: .orange)
            }
            RouteGraph(snapshot: model.snapshot, settings: model.settings, compact: true)
                .padding(.vertical, Theme.xs)
                .card(padding: Theme.s)
            LevelsCard(levels: levels, output: model.snapshot.current(.output))

            VStack(spacing: Theme.m) {
                RouteRow(model: model, tester: tester, direction: .output)
                OutputVolume(model: model).padding(.leading, 29.pt)
                Divider().opacity(0.6)
                RouteRow(model: model, tester: tester, direction: .input)
                if tester.mode == .meter || tester.mode == .recording {
                    LevelMeter(level: tester.level, peak: tester.peak).frame(height: 7.pt).padding(.leading, 29.pt)
                        .transition(.opacity)
                }
            }
            .card()

            StereoQuestion(model: model, tester: tester)
            TestProblem(tester: tester)

            let shown = model.findings.filter { $0.severity >= .warn || $0.id == "callhold" || $0.id == "lost" || $0.busy }
            if !shown.isEmpty {
                VStack(alignment: .leading, spacing: Theme.m) {
                    ForEach(shown.prefix(2)) { f in
                        FindingRow(finding: f, compact: true) { model.perform($0) }
                    }
                    if shown.count > 2 {
                        Button("+\(shown.count - 2) more in Doctor") { openDoctor() }
                            .buttonStyle(.link).font(Theme.small)
                    }
                }
                .card()
                .transition(.opacity)
            }
            if let toast = model.toast {
                Label(toast, systemImage: "info.circle")
                    .font(Theme.small).foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.xs)
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9.pt) {
            Image(nsImage: IconArt.appIconImage()).resizable().frame(width: 28.pt, height: 28.pt)
            VStack(alignment: .leading, spacing: 1.pt) {
                Text("Audio Doctor").font(Theme.title(14))
                HStack(spacing: 6.pt) {
                    // A read that outlasts half a second changes only the line that says when devices were read.
                    if model.slowRead && !model.readStuck {
                        ProgressView().controlSize(.mini)
                        Text("Reading devices").font(.system(size: 11.pt)).foregroundStyle(.secondary)
                    } else {
                        HealthLine(findings: model.findings, checking: !model.hasRead)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1.pt) {
                Toggle("Auto-heal", isOn: Binding(get: { model.settings.enabled }, set: { model.settings.enabled = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .accessibilityLabel("Auto-heal")
                    .disabled(model.observeOnly)
                Text("Auto-heal").font(.system(size: 9.pt)).foregroundStyle(.tertiary)
            }
            .hint(model.observeOnly ? "Observe-only: nothing changes this session"
                  : model.settings.enabled ? "Auto-heal on: devices follow your order"
                  : "Auto-heal off: devices change only when you pick")
        }
    }

    /// The panel's tooltip line. With nothing under the pointer it says when the devices were read,
    /// so the line is never empty and never stale.
    private var hintLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tl in
            Text(hint.isEmpty ? restingHint(at: tl.date) : hint)
                .font(.system(size: 11.pt))
                .foregroundStyle(hint.isEmpty ? .tertiary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.xs)
        }
    }

    private func restingHint(at now: Date) -> String {
        if !model.hasRead || model.slowRead { return "Checking" }
        let secs = Int(now.timeIntervalSince(model.readAt))
        return secs < 5 ? "Checked just now" : secs < 60 ? "Checked \(secs) s ago" : "Checked \(secs / 60) min ago"
    }

    private var footer: some View {
        HStack(spacing: 6.pt) {
            ChipButton(title: "Doctor", symbol: "stethoscope", tint: .primary) { openDoctor() }
            Spacer()
            ForEach(SystemLink.shortcuts) { link in
                IconButton(symbol: link.symbol, label: link.title) { link.open() }
            }
            IconButton(symbol: "gearshape", label: "Settings", action: openSettings)
            IconButton(symbol: "power", label: "Quit Audio Doctor") { NSApp.terminate(nil) }
        }
    }
}

/// A one-line coloured notice.
struct Banner: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: Theme.s) {
            Capsule().fill(tint).frame(width: 3.pt, height: 16.pt)
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.pt, weight: .medium))
        .card(padding: Theme.s)
    }
}

/// "Healthy" / "2 issues" with a coloured dot, used in headers. Until the first read
/// has landed it says "Checking", because no summary word is true yet.
struct HealthLine: View {
    let findings: [Finding]
    var checking = false

    var body: some View {
        let worst = Diagnosis.worst(findings)
        let issues = findings.filter { $0.severity >= .warn }.count
        HStack(spacing: 4.pt) {
            Circle().fill(checking ? Color.secondary.opacity(0.4) : worst.color).frame(width: 6.pt, height: 6.pt)
                .shadow(color: checking ? .clear : worst.color.opacity(0.7), radius: 3)
                .animation(Motion.slow, value: worst)
            Text(checking ? "Checking"
                 : issues == 0 ? (worst == .ok ? "Healthy" : "Working, see notes")
                 : issues == 1 ? "1 issue" : "\(issues) issues")
                .font(.system(size: 11.pt)).foregroundStyle(.secondary)
        }
        .hint(checking ? nil : findings.first(where: { $0.severity == worst && worst > .ok })?.title
              ?? (worst == .ok ? "Audio looks healthy" : nil))
    }
}

/// One direction of the route: the device in use, why it's that one, a
/// picker to change it, the step buttons, and a test button.
struct RouteRow: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    let direction: Direction
    @State private var overName = false

    var body: some View {
        let current = model.snapshot.current(direction)
        let inUse = current.map(isInUse) ?? false
        let callMode = current.map { $0.isInCallMode || ($0.direction == .input && $0.transport.isBluetooth && inUse) } ?? false
        HStack(alignment: .center, spacing: 7.pt) {
            DeviceTile(symbol: current?.symbol ?? (direction == .output ? (model.hasRead ? "speaker.slash" : "speaker")
                                                   : (model.hasRead ? "mic.slash" : "mic")),
                       inUse: current != nil, callMode: callMode, here: current != nil, side: 22.pt)
                .animation(Motion.slow, value: current?.id)
            VStack(alignment: .leading, spacing: 2.pt) {
                HStack(spacing: 6.pt) {
                    Text(direction == .output ? "OUTPUT" : "INPUT")
                        .font(.system(size: 9.pt, weight: .semibold)).foregroundStyle(.tertiary).fixedSize()
                    if let current { FormatBadge(device: current, inUse: inUse) }
                }
                Button {
                    DevicePopup.show(model: model, direction: direction)
                } label: {
                    HStack(spacing: 4.pt) {
                        // A new device rises into the place of the old one.
                        Text(current?.name ?? (model.hasRead ? "None" : "Checking")).font(.system(size: 12.5.pt, weight: .semibold)).lineLimit(1)
                            .id(current?.id)
                            .transition(Motion.still ? .opacity : .push(from: .bottom))
                        if model.overrides[direction] != nil {
                            Image(systemName: "pin.fill").font(.system(size: 8.pt)).foregroundStyle(.orange)
                                .hint("Pinned by you (undo with Back to automatic)")
                        }
                        Image(systemName: "chevron.down").font(.system(size: 8.pt, weight: .bold)).foregroundStyle(.secondary)
                            .offset(y: overName && !model.observeOnly && !Motion.still ? 1.5.pt : 0)
                    }
                    .clipped()
                    .animation(Motion.slow, value: current?.id)
                    .padding(.vertical, 1.pt)
                    .wash(overName && !model.observeOnly, reach: 5.pt)
                    .contentShape(Rectangle())
                    .onHover { overName = $0 }
                }
                .buttonStyle(PressStyle())
                .disabled(model.observeOnly)
                .hint(model.observeOnly ? "Observe-only: picking is off"
                      : "Choose \(direction == .output ? "an output" : "an input") device")
                if let why = model.explanations[direction], !model.observeOnly {
                    Text(why).font(.system(size: 10.pt)).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4.pt)
            VStack(spacing: 0) {
                IconButton(symbol: "chevron.up", label: "Previous \(direction.rawValue) device",
                           help: model.observeOnly ? Self.observeHint : model.stepTarget(direction, down: false), size: 9.pt) {
                    model.step(direction, down: false)
                }
                .disabled(model.observeOnly || !model.canStep(direction, down: false))
                IconButton(symbol: "chevron.down", label: "Next \(direction.rawValue) device",
                           help: model.observeOnly ? Self.observeHint : model.stepTarget(direction, down: true), size: 9.pt) {
                    model.step(direction, down: true)
                }
                .disabled(model.observeOnly || !model.canStep(direction, down: true))
            }
            testButton(current)
        }
    }

    private static let observeHint = "Observe-only: nothing changes this session"

    private func isInUse(_ d: DeviceInfo) -> Bool {
        model.snapshot.clients.contains { c in
            !c.isSelf && (d.direction == .input ? c.isRecording && c.inputDeviceIDs.contains(d.objectID)
                : c.isPlaying && c.outputDeviceIDs.contains(d.objectID))
        }
    }

    @ViewBuilder private func testButton(_ current: DeviceInfo?) -> some View {
        if direction == .output {
            let playing: Bool = { if case .tone = tester.mode { return true }; return false }()
            let blocked = tester.isBusy && !playing || current == nil
            IconButton(symbol: playing ? "speaker.wave.3.fill" : "play.circle",
                       label: playing ? "Stop the stereo check" : "Play the stereo check",
                       help: playing ? "Stop the sound"
                           : current == nil ? "No output device to play on"
                           : blocked ? "Waiting for the running test to finish"
                           : "Play a low note left, then a high note right") {
                playing ? tester.stop() : tester.stereoCheck()
            }
            .symbolEffect(.variableColor.iterative, isActive: playing)
            .disabled(blocked)
        } else {
            let on = tester.mode == .meter
            let asking = tester.waitingForMic == .meter
            let headset = current?.transport.isBluetooth == true
            let blocked = tester.isBusy && !on || current == nil
            IconButton(symbol: on ? "stop.circle.fill" : "mic.circle",
                       label: on ? "Stop the mic level" : "Show the mic level",
                       help: asking ? "Waiting for microphone permission"
                           : on ? "Stop the mic level"
                           : current == nil ? "No mic to test"
                           : blocked ? "Waiting for the running test to finish"
                           : headset ? "Show the mic level (a headset mic enters call mode)" : "Show the mic level",
                       busy: asking) {
                if on { tester.stop() } else if !asking { tester.startMeter() }
            }
            .disabled(blocked && !asking)
        }
    }
}

/// After the left/right check: did it sound right? A "no" explains mono and
/// offers the fix when the output is a headset in call mode.
struct StereoQuestion: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester

    var body: some View {
        if tester.askStereo {
            HStack(alignment: .top, spacing: Theme.s) {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.teal)
                VStack(alignment: .leading, spacing: Theme.s) {
                    Text("Lower note only on the left, higher note only on the right?").font(Theme.title(12))
                    HStack(spacing: 6.pt) {
                        Button("Yes, sounded right") { tester.answerStereo(heardCorrectly: true) }.controlSize(.small)
                        Button("No") { tester.answerStereo(heardCorrectly: false) }.controlSize(.small)
                    }
                }
            }
            .card()
        } else if tester.stereoFailed {
            let out = model.snapshot.current(.output)
            VStack(alignment: .leading, spacing: 6.pt) {
                Text("The output is playing mono").font(.system(size: 11.5.pt, weight: .semibold))
                Text(out?.transport.isBluetooth == true
                     ? "A Bluetooth headset plays mono while in call mode. Reconnecting it usually brings stereo back."
                     : "The device or its settings are mixing both sides together. Check Audio MIDI Setup's speaker configuration.")
                    .font(.system(size: 10.5.pt)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6.pt) {
                    if let out, out.transport.isBluetooth, !model.observeOnly {
                        ActionButton(action: .restoreStereo(out), primary: true) { model.perform(.restoreStereo(out)) }
                    } else {
                        ActionButton(action: .openLink(.midiSetup), primary: true) { SystemLink.midiSetup.open() }
                    }
                    ActionButton(action: .dismiss("mono"), primary: false) { tester.answerStereo(heardCorrectly: true) }
                }
            }
            .card()
        }
    }
}

/// A failed sound test, with the place to fix it.
struct TestProblem: View {
    @ObservedObject var tester: AudioTester

    var body: some View {
        if let n = tester.notice, tester.problem == nil {
            Label(n, systemImage: "info.circle")
                .font(Theme.small).foregroundStyle(.secondary)
                .padding(.horizontal, Theme.xs)
                .transition(.opacity)
        }
        if let p = tester.problem {
            HStack(alignment: .top, spacing: 8.pt) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 5.pt) {
                    Text(p.message).font(.system(size: 11.pt)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6.pt) {
                        if let link = p.link {
                            ActionButton(action: .openLink(link), primary: true) { link.open() }
                        }
                        ActionButton(action: .dismiss("test"), primary: false) { tester.dismissProblem() }
                    }
                }
            }
            .card()
        }
    }
}

/// The output volume, honest about mute and devices that set volume themselves.
struct OutputVolume: View {
    @ObservedObject var model: DoctorModel

    var body: some View {
        if model.snapshot.current(.output) == nil {
            EmptyView()
        } else if !model.outputVolumeSettable {
            Label("Volume is set on the device itself", systemImage: "speaker.wave.2")
                .font(.system(size: 10.pt)).foregroundStyle(.tertiary)
        } else if let v = model.outputVolume {
            VolumeSlider(value: v, muted: model.outputMuted, enabled: !model.observeOnly) { model.setOutputVolume($0) }
        }
    }
}

/// A small borderless symbol button with a hover highlight.
struct IconButton: View {
    let symbol: String
    /// The accessible name, since an icon has no text of its own.
    let label: String
    /// The hint for the pointer resting here; also the reason when disabled. Defaults to the label.
    var help: String?
    var size: CGFloat = 12.pt
    /// Swap the icon for a small spinner while the control waits on something.
    var busy = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol).font(.system(size: size, weight: .medium))
                }
            }
            .frame(width: size + 12.pt, height: size + 10.pt)
            .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.secondary.opacity(hover && enabled ? 0.18 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(depth: 0.88))
        .foregroundStyle(!enabled ? Color.secondary.opacity(0.35) : hover ? Color.primary : Color.secondary)
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .hint(help ?? label)
    }
}

struct VolumeSlider: View {
    let value: Float
    let muted: Bool
    let enabled: Bool
    let set: (Float) -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6.pt) {
            // The waves fill as the volume rises, all in one width so the slider never shifts.
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: Double(value))
                .font(.system(size: 10.pt))
                .foregroundStyle(muted ? Color.orange : hover ? Color.primary : Color.secondary)
                .frame(width: 16.pt, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { set(Float($0)) }), in: 0...1)
                .controlSize(.mini).disabled(!enabled)
                .opacity(muted ? 0.45 : 1)
            Text(muted ? "Muted" : "\(Int((value * 100).rounded()))%")
                .font(.system(size: 10.pt, weight: hover ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(muted ? Color.orange : hover ? Color.primary : Color.secondary)
                .frame(width: 38.pt, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .hint(!enabled ? "Observe-only: nothing changes this session" : muted ? "Output is muted" : "Output volume")
    }
}

/// The mic test's level, drawn as the Levels card draws its own.
struct LevelMeter: View {
    let level: Float
    let peak: Float

    var body: some View {
        SegmentMeter(level: level, peak: peak).accessibilityLabel("Mic level")
    }
}
