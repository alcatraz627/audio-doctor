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

    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .bad: return "xmark.octagon.fill"
        }
    }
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

/// The rounded picture of a device: lit in the app's colours while in use, red in call mode.
struct DeviceTile: View {
    let symbol: String
    var inUse = false
    var callMode = false
    var here = true
    var side: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
            .fill(callMode ? AnyShapeStyle(Color.red) : inUse ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Theme.well))
            .frame(width: side, height: side)
            .overlay {
                Image(systemName: symbol).font(.system(size: side * 0.46, weight: .semibold))
                    .foregroundStyle(inUse || callMode ? AnyShapeStyle(Color.white) : here ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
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

/// A small coloured pill showing a device's audio format, red in call mode.
struct FormatBadge: View {
    let device: DeviceInfo
    /// Whether an app is using the device right now. A Bluetooth mic always
    /// reports call quality, but only drags the headset into call mode when used.
    var inUse = false

    private var look: (text: String, color: Color, help: String) {
        if device.isInCallMode {
            return ("CALL MODE · \(device.formatLabel)", .red, "Call mode: low quality both ways while its mic is open")
        }
        if device.direction == .input, device.transport.isBluetooth {
            return inUse
                ? ("CALL MODE · \(device.formatLabel)", .red, "Recording from this mic forces call mode")
                : ("headset mic · call quality", .orange, "Using this mic puts its headset in call mode")
        }
        return (device.formatLabel, .secondary, "\(device.transport.label), \(device.formatLabel)")
    }

    var body: some View {
        let l = look
        Text(l.text)
            .font(.system(size: 9.5.pt, weight: .medium).monospacedDigit())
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
                Text(finding.title).font(Theme.title(12))
                    .fixedSize(horizontal: false, vertical: true)
                Text(finding.detail)
                    .font(.system(size: 11.pt))
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 4 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if !finding.actions.isEmpty {
                    FlowLayout(spacing: 6.pt, lineSpacing: 4) {
                        ForEach(Array(finding.actions.enumerated()), id: \.offset) { i, action in
                            ActionButton(action: action, primary: i == 0) { perform(action) }
                        }
                    }
                    .padding(.top, 3.pt)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
    }
}

/// A fix button: the first action of a finding is filled, the rest are quiet.
struct ActionButton: View {
    let action: FixAction
    let primary: Bool
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            Text(action.label)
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
