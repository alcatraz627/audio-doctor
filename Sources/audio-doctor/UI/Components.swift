import SwiftUI

/// Where a control's one-line hint goes. An ordinary window shows it as a tooltip.
/// The click panel never shows tooltips (it is a non-activating panel), so it says
/// the hint in its own foot line. The hover card ignores the mouse and has neither.
enum HintMedium {
    case tooltip
    case line(Binding<String>)
    case none
}

private struct HintMediumKey: EnvironmentKey {
    static let defaultValue = HintMedium.tooltip
}

extension EnvironmentValues {
    var hintMedium: HintMedium {
        get { self[HintMediumKey.self] }
        set { self[HintMediumKey.self] = newValue }
    }
}

private struct Hinted: ViewModifier {
    let text: String?
    @Environment(\.hintMedium) private var medium

    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            switch medium {
            case .tooltip:
                content.help(text)
            case .line(let hint):
                content.onHover { inside in
                    if inside { hint.wrappedValue = text } else if hint.wrappedValue == text { hint.wrappedValue = "" }
                }
            case .none:
                content
            }
        } else {
            content
        }
    }
}

extension View {
    /// Says `text` when the pointer rests here: a tooltip in a window, the foot line in the panel.
    func hint(_ text: String?) -> some View { modifier(Hinted(text: text)) }
}

extension Severity {
    var color: Color {
        switch self {
        case .ok: return .green
        case .info: return .blue
        case .warn: return .orange
        case .bad: return .red
        }
    }

    var ink: Color { self == .warn ? Theme.amber : color }

    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .bad: return "xmark.octagon.fill"
        }
    }
}

extension AudioSnapshot.CallState {
    /// Amber for a call, which ends by itself. Red is kept for a headset that is stuck.
    var color: Color { (self == .stuck ? Severity.bad : .warn).color }
    /// The same for words.
    var ink: Color { (self == .stuck ? Severity.bad : .warn).ink }
}

extension DeviceRef {
    /// A picture for a device that may not be here to ask: a remembered Bluetooth address means headphones or a speaker.
    func symbol(_ direction: Direction, live: DeviceInfo?) -> String {
        if let live { return live.symbol }
        if uid?.hasPrefix("BuiltIn") == true { return direction == .output ? "laptopcomputer" : "mic.fill" }
        return wearable(name) ?? (direction == .output ? "hifispeaker.fill" : "mic.fill")
    }
}

/// What a wireless device looks like, going by its name, since Bluetooth says only that it makes sound.
private func wearable(_ name: String) -> String? {
    let n = name.lowercased()
    if ["buds", "pods", "earbuds"].contains(where: n.contains) { return "earbuds" }
    if ["jbl go", "jbl flip", "jbl charge", "jbl clip", "jbl xtreme", "speaker", "soundlink", "boom", "homepod"].contains(where: n.contains) {
        return "hifispeaker.fill"
    }
    return ["bose", "head", "wh-", "beats"].contains(where: n.contains) ? "headphones" : nil
}

/// The rounded picture of a device: lit in the app's colours while in use, amber in a call, red when stuck.
struct DeviceTile: View {
    let symbol: String
    var inUse = false
    var call: AudioSnapshot.CallState?
    var here = true
    var side: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
            .fill(call.map { AnyShapeStyle($0.color) } ?? (inUse ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Theme.well)))
            .frame(width: side, height: side)
            .overlay {
                Image(systemName: symbol).font(.system(size: side * 0.46, weight: .semibold))
                    .foregroundStyle(inUse || call != nil ? AnyShapeStyle(Color.white) : here ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            }
    }
}

extension DeviceInfo {
    var symbol: String {
        // Inputs always read as a mic, so the two sides of the route are never mistaken for each other.
        if direction == .input { return transport.isBluetooth ? wearable(name) ?? "headphones" : isVirtual ? "waveform" : "mic.fill" }
        if transport.isBluetooth { return wearable(name) ?? "headphones" }
        switch transport {
        case .builtIn: return "laptopcomputer"
        case .hdmi, .displayPort, .thunderbolt: return "display"
        case .airPlay: return "airplayaudio"
        default: return "speaker.wave.2"
        }
    }
}

/// A small coloured pill showing a device's audio format, coloured in call mode.
struct FormatBadge: View {
    let device: DeviceInfo
    /// A Bluetooth mic always reports call quality, but only drags the headset
    /// into call mode when used.
    var call: AudioSnapshot.CallState?

    private var look: (text: String, color: Color, help: String) {
        if let call {
            return (["Call mode", device.rateLabel].compactMap { $0 }.joined(separator: " · "), call.ink,
                    call == .stuck ? "Mono, though nothing records from its mic" : "Mono both ways while its mic is in use")
        }
        if device.direction == .input, device.transport.isBluetooth {
            return ("Call quality", Theme.amber, "Using this mic puts its headset in call mode")
        }
        return (device.formatLabel, .secondary, "\(device.transport.label), \(device.formatLabel)")
    }

    var body: some View {
        let l = look
        Text(l.text)
            .font(.system(size: 10.5.pt, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5.pt)
            .padding(.vertical, 1.pt)
            .background(Capsule().fill(l.color.opacity(l.color == .secondary ? 0.12 : 0.18)))
            .foregroundStyle(l.color)
            .hint(l.help)
    }
}

/// One finding with its fix buttons, used in the menu and the Doctor window.
/// Actions sit under the text so a long label never squeezes the explanation.
struct FindingRow: View {
    let finding: Finding
    let compact: Bool
    /// The headline above already says the title, so this starts at the cause.
    var named = false
    /// The first of several: its fix is the filled one, so two never compete.
    var leads = true
    /// What came of the last press here.
    var said: String?
    let perform: (FixAction) -> Void
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.s) {
            Capsule().fill(finding.severity.color).frame(width: 3.pt).padding(.vertical, 1.pt)
                .shadow(color: finding.severity.color.opacity(hover ? 0.9 : 0), radius: 4)
            if finding.busy {
                ProgressView().controlSize(.small).frame(width: 16.pt)
            } else {
                Image(systemName: finding.severity.symbol)
                    .font(.system(size: 13.pt))
                    .foregroundStyle(finding.severity.color)
                    .frame(width: 16.pt)
            }
            VStack(alignment: .leading, spacing: 3.pt) {
                if !named {
                    Text(finding.title).font(Theme.title(12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(finding.detail)
                    .font(.system(size: named ? 12.pt : 11.pt))
                    .foregroundStyle(named ? .primary : .secondary)
                    .lineLimit(compact ? 4 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if !finding.actions.isEmpty {
                    FlowLayout(spacing: 6.pt, lineSpacing: 4) {
                        ForEach(Array(finding.actions.enumerated()), id: \.offset) { i, action in
                            ActionButton(action: action, primary: leads && i == 0) { perform(action) }
                        }
                    }
                    .padding(.top, 3.pt)
                }
                if let said { Text(said).font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
    }
}

/// The findings as rows, in one card. What a press came to is said under the button that was pressed.
struct FindingCard: View {
    @ObservedObject var model: DoctorModel
    let findings: [Finding]
    let compact: Bool
    /// How many more there are, and where they are.
    var more: (count: Int, open: () -> Void)?

    var body: some View {
        if !findings.isEmpty {
            VStack(alignment: .leading, spacing: Theme.m) {
                ForEach(findings) { f in
                    FindingRow(finding: f, compact: compact, named: Diagnosis.isNamed(f, in: model.findings), leads: f.id == findings.first?.id,
                               said: model.toastFrom == f.id ? model.toast : nil) { model.perform($0, from: f.id) }
                }
                if let more, more.count > 0 {
                    Button("+\(more.count) more in Doctor", action: more.open).buttonStyle(.link).font(Theme.small)
                }
            }
            .card(padding: compact ? Theme.m : Theme.l)
            .transition(.opacity)
        }
    }
}

/// What a press came to, for one that was made on no finding or on one that has gone.
struct ToastLine: View {
    @ObservedObject var model: DoctorModel
    let findings: [Finding]

    var body: some View {
        if let toast = model.toast, !findings.contains(where: { $0.id == model.toastFrom }) {
            Label(toast, systemImage: "info.circle")
                .font(Theme.small).foregroundStyle(.secondary)
                .padding(.horizontal, Theme.xs)
                .transition(.opacity)
        }
    }
}

/// A fix button: the first action of the first finding is filled, the rest are quiet.
struct ActionButton: View {
    let action: FixAction
    let primary: Bool
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 4.pt) {
                Image(systemName: action.symbol)
                Text(action.label).lineLimit(1)
            }
                .font(.system(size: 10.5.pt, weight: .semibold))
                .padding(.horizontal, 9.pt).padding(.vertical, 3.5.pt)
                .background(Capsule().fill(primary ? Color.accentColor.opacity(hover ? 1 : 0.88)
                                                   : Color.secondary.opacity(hover ? 0.22 : 0.12)))
                .foregroundStyle(primary ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .hint(action.help)
    }
}
