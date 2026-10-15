import AppKit

/// Shortcuts to the macOS panels and tools that deal with audio.
enum SystemLink: CaseIterable, Identifiable {
    case sound, bluetooth, midiSetup, micPrivacy, bluetoothPrivacy, audioCapturePrivacy, loginItems

    /// The four shown as shortcuts; the rest are only offered as fixes.
    static let shortcuts: [SystemLink] = [.sound, .bluetooth, .midiSetup, .micPrivacy]

    var id: Self { self }

    var title: String {
        switch self {
        case .sound: return "Sound Settings"
        case .bluetooth: return "Bluetooth Settings"
        case .midiSetup: return "Audio MIDI Setup"
        case .micPrivacy: return "Microphone Privacy"
        case .bluetoothPrivacy: return "Bluetooth Privacy"
        case .audioCapturePrivacy: return "Allow System Audio Recording"
        case .loginItems: return "Login Items"
        }
    }

    var symbol: String {
        switch self {
        case .sound: return "speaker.wave.2"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .midiSetup: return "pianokeys"
        case .micPrivacy: return "hand.raised"
        case .bluetoothPrivacy: return "lock.shield"
        case .audioCapturePrivacy: return "waveform.badge.mic"
        case .loginItems: return "person.badge.clock"
        }
    }

    func open() {
        switch self {
        case .sound: url("x-apple.systempreferences:com.apple.Sound-Settings.extension")
        case .bluetooth: url("x-apple.systempreferences:com.apple.BluetoothSettings")
        case .micPrivacy: url("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .bluetoothPrivacy: url("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        case .audioCapturePrivacy: url("x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")
        case .loginItems: url("x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        case .midiSetup:
            let app = URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app")
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func url(_ s: String) {
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }
}
