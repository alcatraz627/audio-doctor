import Foundation

/// Which way sound flows through a device: out to your ears, or in from a mic.
enum Direction: String, Codable, CaseIterable, Hashable {
    case output, input

    var label: String { self == .output ? "Output" : "Input" }
}

/// How a device is attached. Bluetooth matters most: it is the only transport
/// that silently drops to low-quality "call mode" when its mic is opened.
enum Transport: String, Codable, Hashable {
    case builtIn, bluetooth, bluetoothLE, usb, hdmi, displayPort, airPlay, aggregate, virtual, thunderbolt, other

    var isBluetooth: Bool { self == .bluetooth || self == .bluetoothLE }

    var label: String {
        switch self {
        case .builtIn: return "Built-in"
        case .bluetooth: return "Bluetooth"
        case .bluetoothLE: return "Bluetooth LE"
        case .usb: return "USB"
        case .hdmi: return "HDMI"
        case .displayPort: return "DisplayPort"
        case .airPlay: return "AirPlay"
        case .aggregate: return "Aggregate"
        case .virtual: return "Virtual"
        case .thunderbolt: return "Thunderbolt"
        case .other: return "Other"
        }
    }
}

/// One audio endpoint as the app sees it: a device in ONE direction.
///
/// A CoreAudio device with both speakers and a mic shows up as two of these,
/// one per direction, so every list and decision in the app is one-directional.
/// The policy code works on this plain value and never on CoreAudio IDs, which
/// is what lets `--self-test` exercise it with made-up devices.
struct DeviceInfo: Identifiable, Hashable {
    let objectID: UInt32
    let uid: String
    let name: String
    let direction: Direction
    let transport: Transport
    let channels: Int
    let sampleRate: Double
    let isRunning: Bool
    /// Some devices (certain virtual and aggregate ones) refuse to be the system default.
    var canBeDefault = true

    var id: String { "\(uid)|\(direction.rawValue)" }

    /// Software devices made by apps like Zoom, Teams or BlackHole, not real hardware.
    var isVirtual: Bool { transport == .virtual || transport == .aggregate }

    /// A Bluetooth headset's output dropped to the hands-free profile because
    /// its mic is open: 8, 16 or 24 kHz, often mono. Music mode is 44.1 kHz+.
    /// Only outputs: a Bluetooth mic always reports a low rate, so for inputs
    /// the question is whether something records, which needs the snapshot.
    var isInCallMode: Bool {
        guard transport.isBluetooth, direction == .output else { return false }
        return (sampleRate > 0 && sampleRate <= 32_000) || channels == 1
    }

    /// The hardware address of a Bluetooth device, taken from its UID.
    /// macOS formats Bluetooth UIDs as "AA-BB-CC-DD-EE-FF:output".
    var bluetoothAddress: String? {
        guard transport.isBluetooth else { return nil }
        let head = uid.split(separator: ":").first.map(String.init) ?? uid
        let parts = head.split(separator: "-")
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return parts.joined(separator: ":")
    }

    var formatLabel: String {
        rateLabel.map { "\(channelLabel) · \($0)" } ?? "format unknown"
    }

    /// "48 kHz", or nil when the device doesn't say.
    var rateLabel: String? { sampleRate >= 1000 ? String(format: "%g kHz", (sampleRate / 100).rounded() / 10) : nil }

    /// Call mode is mono whatever the stream config claims.
    var channelLabel: String { isInCallMode || channels == 1 ? "mono" : channels == 2 ? "stereo" : "\(channels) ch" }

    /// True when two endpoints are the same physical gadget, such as the
    /// speaker side and the mic side of one headset.
    func isSameHardware(as other: DeviceInfo) -> Bool {
        if let a = bluetoothAddress, let b = other.bluetoothAddress { return a == b }
        return name == other.name && transport == other.transport
    }
}

/// An app currently making or capturing sound, and on which devices.
struct ClientInfo: Identifiable, Hashable {
    let pid: Int32
    let bundleID: String?
    let name: String
    let outputDeviceIDs: [UInt32]
    let inputDeviceIDs: [UInt32]
    let isPlaying: Bool
    let isRecording: Bool
    /// Audio Doctor itself, which shows up while a sound test runs.
    var isSelf = false
    /// Interface sounds from macOS (volume clicks, alerts), not an app you're using.
    var isSystem = false

    /// Worth showing in logs, history and counts.
    var isNotable: Bool { !isSelf && !isSystem }

    var id: Int32 { pid }
}

/// Everything the app knows about the audio system at one instant.
struct AudioSnapshot {
    var devices: [DeviceInfo] = []
    var defaultOutputID: UInt32 = 0
    var defaultInputID: UInt32 = 0
    var clients: [ClientInfo] = []
    /// False when macOS can't tell us which apps use audio. Then an empty
    /// `clients` means "unknown", not "nobody", and nothing may act on it.
    var clientsAvailable = true
    var takenAt = Date.distantPast
    /// A sound test is running, so Audio Doctor's own use of sound is worth showing. At any other
    /// time that is only its level meters listening in.
    var isTesting = false

    /// The same devices, defaults and apps, whenever each was read.
    func sameContent(as o: AudioSnapshot) -> Bool {
        devices == o.devices && defaultOutputID == o.defaultOutputID && defaultInputID == o.defaultInputID
            && clients == o.clients && clientsAvailable == o.clientsAvailable && isTesting == o.isTesting
    }

    /// Is anything recording anywhere? A running mic counts even with no
    /// visible client, which is how a recorder behind a Zoom/Teams virtual
    /// device or an unreadable app list looks. Deliberately errs towards yes.
    var anyoneRecording: Bool {
        clients.contains { $0.isRecording && !$0.isSelf } || devices(.input).contains { $0.isRunning }
    }

    /// Is the mic side of this headset open, by any app, seen or not?
    func headsetMicOpen(_ device: DeviceInfo) -> Bool {
        devices(.input).contains { $0.isSameHardware(as: device) && $0.isRunning }
    }

    /// A virtual or aggregate input is running: a call app may be recording through it.
    var virtualInputRunning: Bool {
        devices(.input).contains { $0.isVirtual && $0.isRunning }
    }

    func devices(_ direction: Direction) -> [DeviceInfo] {
        devices.filter { $0.direction == direction }
    }

    func current(_ direction: Direction) -> DeviceInfo? {
        let id = direction == .output ? defaultOutputID : defaultInputID
        return devices.first { $0.objectID == id && $0.direction == direction }
    }

    func device(objectID: UInt32, _ direction: Direction) -> DeviceInfo? {
        devices.first { $0.objectID == objectID && $0.direction == direction }
    }

    /// The devices an app is using in one direction. One that names none is on the default;
    /// empty when it isn't using sound that way, or uses a device that isn't shown.
    func devices(of app: ClientInfo, _ d: Direction) -> [DeviceInfo] {
        guard d == .output ? app.isPlaying : app.isRecording else { return [] }
        let named = d == .output ? app.outputDeviceIDs : app.inputDeviceIDs
        return (named.isEmpty ? [d == .output ? defaultOutputID : defaultInputID] : named).compactMap { device(objectID: $0, d) }
    }

    /// The apps playing to or recording from this device right now.
    func users(of device: DeviceInfo) -> [ClientInfo] {
        clients.filter { devices(of: $0, device.direction).contains { $0.id == device.id } }
    }

    /// Whether a headset is in call mode, and if so whether that is a call or a fault.
    enum CallState { case call, stuck }

    /// Nil for a device in its usual quality. A headset is stuck only when everything that
    /// records can be seen and nothing does; its mic is in a call while something records from it.
    func callState(_ device: DeviceInfo) -> CallState? {
        if device.direction == .input {
            return device.transport.isBluetooth && users(of: device).contains { !$0.isSelf } ? .call : nil
        }
        guard device.isInCallMode else { return nil }
        let quiet = recorders(onHardwareOf: device).isEmpty && !headsetMicOpen(device) && !virtualInputRunning
        return quiet && clientsAvailable ? .stuck : .call
    }

    /// Apps recording from any endpoint on the same hardware as `device`.
    func recorders(onHardwareOf device: DeviceInfo) -> [ClientInfo] {
        let mics = devices(.input).filter { $0.isSameHardware(as: device) }.map(\.objectID)
        return clients.filter { c in c.isRecording && c.inputDeviceIDs.contains(where: mics.contains) }
    }
}
