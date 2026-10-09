import SwiftUI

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

extension DeviceInfo {
    var symbol: String {
        // Inputs always read as a mic, so the two sides of the route are never mistaken for each other.
        if direction == .input { return transport.isBluetooth ? "headphones" : isVirtual ? "waveform" : "mic.fill" }
        if transport.isBluetooth { return "headphones" }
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
            return ("CALL MODE · \(device.formatLabel)", .red,
                    "This headset is in low-quality call mode in both directions, because its mic is open.")
        }
        if device.direction == .input, device.transport.isBluetooth {
            return inUse
                ? ("CALL MODE · \(device.formatLabel)", .red, "Recording from this headset mic forces call mode.")
                : ("headset mic · call quality", .orange, "Using this mic will drop its headset into call mode.")
        }
        return (device.formatLabel, .secondary, "\(device.transport.label), \(device.formatLabel)")
    }

    var body: some View {
        let l = look
        Text(l.text)
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(l.color.opacity(l.color == .secondary ? 0.12 : 0.18)))
            .foregroundStyle(l.color)
            .help(l.help)
    }
}

/// One finding with its fix buttons, used in the menu and the Doctor window.
/// Actions sit under the text so a long label never squeezes the explanation.
struct FindingRow: View {
    let finding: Finding
    let compact: Bool
    let perform: (FixAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.s) {
            Capsule().fill(finding.severity.color).frame(width: 3).padding(.vertical, 1)
            Image(systemName: finding.severity.symbol)
                .font(.system(size: 13))
                .foregroundStyle(finding.severity.color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title).font(Theme.title(12))
                    .fixedSize(horizontal: false, vertical: true)
                Text(finding.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 4 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if !finding.actions.isEmpty {
                    FlowLayout(spacing: 6, lineSpacing: 4) {
                        ForEach(Array(finding.actions.enumerated()), id: \.offset) { i, action in
                            ActionButton(action: action, primary: i == 0) { perform(action) }
                        }
                    }
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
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
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 9).padding(.vertical, 3.5)
                .background(Capsule().fill(primary ? Color.accentColor.opacity(hover ? 1 : 0.88)
                                                   : Color.secondary.opacity(hover ? 0.22 : 0.12)))
                .foregroundStyle(primary ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(action.help ?? action.label)
    }
}
