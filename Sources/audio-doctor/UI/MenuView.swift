import SwiftUI

/// The panel that drops from the menu-bar icon on click: the current route
/// at a glance with why it is that way, quick device picks, volume, sound
/// tests, and any fixes.
struct MenuView: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    let levels: LevelMonitor
    let openDoctor: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s) {
            header.padding(.bottom, Theme.xs)
            if model.observeOnly {
                Banner(symbol: "eye", text: "Observe-only: explains, never changes devices.", tint: .orange)
            }
            RouteGraph(snapshot: model.snapshot, settings: model.settings, compact: true)
                .padding(.vertical, Theme.xs)
                .card(padding: Theme.s)
            LevelsCard(levels: levels, output: model.snapshot.current(.output))

            VStack(spacing: Theme.m) {
                RouteRow(model: model, tester: tester, direction: .output)
                OutputVolume(model: model).padding(.leading, 30)
                Divider().opacity(0.6)
                RouteRow(model: model, tester: tester, direction: .input)
                if tester.mode == .meter || tester.mode == .recording {
                    LevelMeter(level: tester.level, peak: tester.peak).frame(height: 6).padding(.leading, 30)
                        .transition(.opacity)
                }
            }
            .card()

            StereoQuestion(model: model, tester: tester)
            TestProblem(tester: tester)

            let shown = model.findings.filter { $0.severity >= .warn || $0.id == "callhold" || $0.id == "lost" }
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
            footer.padding(.top, Theme.xs)
        }
        .padding(Theme.m)
        .frame(width: 340)
        .animation(.easeOut(duration: 0.18), value: tester.mode)
        .animation(.easeOut(duration: 0.18), value: model.findings.map(\.id))
        .animation(.easeOut(duration: 0.18), value: model.toast)
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(nsImage: IconArt.appIconImage()).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Audio Doctor").font(Theme.title(14))
                HStack(spacing: 6) {
                    HealthLine(findings: model.findings)
                    if model.slowRead {
                        ProgressView().controlSize(.mini)
                        Text("reading devices…").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Toggle("Auto-heal", isOn: Binding(get: { model.settings.enabled }, set: { model.settings.enabled = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .accessibilityLabel("Auto-heal")
                    .disabled(model.observeOnly)
                Text("Auto-heal").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
            .help(model.observeOnly ? "Observe-only mode: nothing changes this session"
                  : model.settings.enabled ? "Auto-heal on: keeps devices on your preferred order"
                  : "Auto-heal off: devices change only when you pick one")
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            ChipButton(title: "Doctor", symbol: "stethoscope", tint: .primary) { openDoctor() }
            Spacer()
            ForEach(SystemLink.shortcuts) { link in
                IconButton(symbol: link.symbol, help: link.title) { link.open() }
            }
            IconButton(symbol: "power", help: "Quit Audio Doctor") { NSApp.terminate(nil) }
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
            Capsule().fill(tint).frame(width: 3, height: 16)
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(.primary)
        }
        .font(.system(size: 11, weight: .medium))
        .card(padding: Theme.s)
    }
}

/// "Healthy" / "2 issues" with a coloured dot, used in headers.
struct HealthLine: View {
    let findings: [Finding]

    var body: some View {
        let worst = Diagnosis.worst(findings)
        let issues = findings.filter { $0.severity >= .warn }.count
        HStack(spacing: 4) {
            Circle().fill(worst.color).frame(width: 6, height: 6)
            Text(issues == 0 ? (worst == .ok ? "Healthy" : "Working, see notes")
                 : issues == 1 ? "1 issue" : "\(issues) issues")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

/// One direction of the route: the device in use, why it's that one, a
/// picker to change it, the step buttons, and a test button.
struct RouteRow: View {
    @ObservedObject var model: DoctorModel
    @ObservedObject var tester: AudioTester
    let direction: Direction

    var body: some View {
        let current = model.snapshot.current(direction)
        let inUse = current.map(isInUse) ?? false
        let callMode = current.map { $0.isInCallMode || ($0.direction == .input && $0.transport.isBluetooth && inUse) } ?? false
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: current?.symbol ?? (direction == .output ? "speaker.slash" : "mic.slash"))
                .font(.system(size: 13)).foregroundStyle(callMode ? Color.red : current == nil ? Color.secondary : Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(direction == .output ? "OUTPUT" : "INPUT")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                    if let current { FormatBadge(device: current, inUse: inUse) }
                }
                Button {
                    DevicePopup.show(model: model, direction: direction)
                } label: {
                    HStack(spacing: 4) {
                        Text(current?.name ?? "None").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        if model.overrides[direction] != nil {
                            Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.orange)
                                .help("Pinned by you. Use Back to automatic to undo.")
                        }
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.observeOnly)
                .help(model.observeOnly ? "Observe-only mode: picking is off" : "Choose a \(direction.rawValue) device")
                if let why = model.explanations[direction], !model.observeOnly {
                    Text(why).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            VStack(spacing: 0) {
                IconButton(symbol: "chevron.up", help: model.stepTarget(direction, down: false), size: 9) {
                    model.step(direction, down: false)
                }
                .disabled(model.observeOnly || !model.canStep(direction, down: false))
                IconButton(symbol: "chevron.down", help: model.stepTarget(direction, down: true), size: 9) {
                    model.step(direction, down: true)
                }
                .disabled(model.observeOnly || !model.canStep(direction, down: true))
            }
            testButton(current)
        }
    }

    private func isInUse(_ d: DeviceInfo) -> Bool {
        model.snapshot.clients.contains { c in
            !c.isSelf && (d.direction == .input ? c.isRecording && c.inputDeviceIDs.contains(d.objectID)
                : c.isPlaying && c.outputDeviceIDs.contains(d.objectID))
        }
    }

    @ViewBuilder private func testButton(_ current: DeviceInfo?) -> some View {
        if direction == .output {
            let playing: Bool = { if case .tone = tester.mode { return true }; return false }()
            IconButton(symbol: playing ? "speaker.wave.3.fill" : "play.circle",
                       help: "Play a lower note on the left, then a higher one on the right") {
                playing ? tester.stop() : tester.stereoCheck()
            }
            .symbolEffect(.variableColor.iterative, isActive: playing)
            .disabled(tester.isBusy && !playing || current == nil)
        } else {
            let on = tester.mode == .meter
            let headset = current?.transport.isBluetooth == true
            IconButton(symbol: on ? "stop.circle.fill" : "mic.circle",
                       help: headset ? "Show the mic level. Testing a headset mic puts the headset in call mode while it runs."
                           : "Show the mic level") {
                on ? tester.stop() : tester.startMeter()
            }
            .disabled(tester.isBusy && !on || current == nil)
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
                    HStack(spacing: 6) {
                        Button("Yes, sounded right") { tester.answerStereo(heardCorrectly: true) }.controlSize(.small)
                        Button("No") { tester.answerStereo(heardCorrectly: false) }.controlSize(.small)
                    }
                }
            }
            .card()
        } else if tester.stereoFailed {
            let out = model.snapshot.current(.output)
            VStack(alignment: .leading, spacing: 6) {
                Text("The output is playing mono").font(.system(size: 11.5, weight: .semibold))
                Text(out?.transport.isBluetooth == true
                     ? "A Bluetooth headset plays mono while in call mode. Reconnecting it usually brings stereo back."
                     : "The device or its settings are mixing both sides together. Check Audio MIDI Setup's speaker configuration.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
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
        if let p = tester.problem {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 5) {
                    Text(p.message).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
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
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        } else if let v = model.outputVolume {
            VolumeSlider(value: v, muted: model.outputMuted, enabled: !model.observeOnly) { model.setOutputVolume($0) }
        }
    }
}

/// A small borderless symbol button with a hover highlight.
struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 12
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(width: size + 12, height: size + 10)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(hover && enabled ? 0.18 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(!enabled ? Color.secondary.opacity(0.35) : hover ? Color.primary : Color.secondary)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct VolumeSlider: View {
    let value: Float
    let muted: Bool
    let enabled: Bool
    let set: (Float) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.fill").font(.system(size: 9))
                .foregroundStyle(muted ? Color.orange : Color.secondary.opacity(0.6))
            Slider(value: Binding(get: { Double(value) }, set: { set(Float($0)) }), in: 0...1)
                .controlSize(.mini).disabled(!enabled)
                .opacity(muted ? 0.45 : 1)
            Text(muted ? "Muted" : "\(Int((value * 100).rounded()))%")
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(muted ? Color.orange : Color.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }
}

/// A horizontal mic level bar with a peak tick, green to orange to red.
struct LevelMeter: View {
    let level: Float
    let peak: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [.green, .green, .yellow, .orange, .red], startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) {
                        Capsule().frame(width: geo.size.width * CGFloat(level))
                    }
                    .animation(.linear(duration: 0.08), value: level)
                if peak > 0.01 {
                    Rectangle().fill(Color.primary.opacity(0.7))
                        .frame(width: 2)
                        .offset(x: max(0, geo.size.width * CGFloat(peak) - 1))
                }
            }
        }
    }
}
