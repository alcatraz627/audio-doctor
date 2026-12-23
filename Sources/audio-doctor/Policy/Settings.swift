import Foundation

/// A device you have an opinion about, remembered even while it is unplugged.
///
/// Matched against live devices by UID first and by name second. Bluetooth and
/// USB UIDs can change (a USB UID includes the port), but the name you see is
/// stable, so the name keeps the entry working across replugs and re-pairs.
struct DeviceRef: Codable, Hashable, Identifiable {
    var name: String
    var uid: String?
    /// The one side of the device that is meant, or nil for both. A device with a
    /// speaker and a mic can have the same name and UID on each.
    var direction: Direction?

    var id: String { name + "|" + (uid ?? "") + "|" + (direction?.rawValue ?? "") }

    /// The name, with the side when only one is meant.
    var label: String { direction.map { "\(name) (\($0.rawValue))" } ?? name }

    func matches(_ device: DeviceInfo) -> Bool {
        if let direction, direction != device.direction { return false }
        if let uid, uid == device.uid { return true }
        guard name == device.name else { return false }
        // Two headsets of the same model share a name; a remembered Bluetooth
        // address tells them apart. USB UIDs change with the port, so for
        // everything else the name is still trusted.
        if let uid, let mine = Self.bluetoothHead(uid), let theirs = Self.bluetoothHead(device.uid) { return mine == theirs }
        return true
    }

    private static func bluetoothHead(_ uid: String) -> String? {
        let head = uid.split(separator: ":").first.map(String.init) ?? uid
        let parts = head.split(separator: "-")
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return head.lowercased()
    }

    init(name: String, uid: String? = nil, direction: Direction? = nil) {
        self.name = name
        self.uid = uid
        self.direction = direction
    }

    init(_ device: DeviceInfo) {
        self.init(name: device.name, uid: device.uid)
    }
}

/// Everything the person has configured. Persisted as one JSON blob.
struct DoctorSettings: Codable, Equatable {
    /// The master switch. Off means watch and report, never change anything.
    var enabled = true
    var outputOrder: [DeviceRef] = []
    var inputOrder: [DeviceRef] = []
    /// Devices left out of every list and never chosen automatically.
    var hidden: [DeviceRef] = []
    /// Keep a Bluetooth headset in stereo by choosing a different mic for it.
    var avoidCallMode = true
    /// Reconnect a Bluetooth headset stuck in call mode once nothing records from it.
    var autoRestoreStereo = true
    /// Treat a switch made in Control Center as a deliberate pick, not something to undo.
    var respectManualSwitches = true
    /// Send alert sounds to the same device as everything else.
    var alertsFollowOutput = true

    static let defaults = DoctorSettings(
        outputOrder: [
            DeviceRef(name: "Big Bose"),
            DeviceRef(name: "OnePlus Buds Pro 3"),
            DeviceRef(name: "JBL Go 3"),
            DeviceRef(name: "JBL Flip 5"),
            DeviceRef(name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice"),
        ],
        inputOrder: [
            DeviceRef(name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice"),
            DeviceRef(name: "Big Bose"),
            DeviceRef(name: "OnePlus Buds Pro 3"),
        ],
        hidden: [
            DeviceRef(name: "LG ULTRAWIDE"),
            DeviceRef(name: "Brio 100"),
        ]
    )

    func order(_ direction: Direction) -> [DeviceRef] {
        direction == .output ? outputOrder : inputOrder
    }

    mutating func setOrder(_ direction: Direction, _ refs: [DeviceRef]) {
        if direction == .output { outputOrder = refs } else { inputOrder = refs }
    }

    func isHidden(_ device: DeviceInfo) -> Bool {
        hidden.contains { $0.matches(device) }
    }

    /// Hide or show one row of the device list. Hiding remembers that exact device and
    /// side, so neither a same-named twin nor the device's other side goes with it. An
    /// older entry that hides both sides keeps hiding the one that was not asked for.
    mutating func setHidden(_ device: DeviceInfo, _ hide: Bool, among devices: [DeviceInfo]) {
        guard !hide else {
            if !isHidden(device) { hidden.append(DeviceRef(name: device.name, uid: device.uid, direction: device.direction)) }
            return
        }
        let both = hidden.filter { $0.direction == nil && $0.matches(device) }
        hidden.removeAll { $0.matches(device) }
        let other: Direction = device.direction == .output ? .input : .output
        for ref in both where devices.contains(where: { $0.direction == other && ref.matches($0) }) {
            hidden.append(DeviceRef(name: ref.name, uid: ref.uid, direction: other))
        }
    }

    /// Position in the preference order, or nil when the device is not listed.
    func rank(of device: DeviceInfo) -> Int? {
        order(device.direction).firstIndex { $0.matches(device) }
    }

    /// Tie list entries to the real devices they match. A name-only entry
    /// remembers the UID of the one device carrying that name, and an entry
    /// whose UID shows up under a new name follows the rename. Returns true
    /// when anything changed.
    mutating func learn(from devices: [DeviceInfo]) -> Bool {
        var changed = false
        for d in Direction.allCases {
            var refs = order(d)
            let live = devices.filter { $0.direction == d }
            for i in refs.indices {
                if let uid = refs[i].uid, let dev = live.first(where: { $0.uid == uid }), dev.name != refs[i].name {
                    refs[i].name = dev.name
                    changed = true
                } else if refs[i].uid == nil {
                    let named = live.filter { $0.name == refs[i].name }
                    if named.count == 1 {
                        refs[i].uid = named[0].uid
                        changed = true
                    }
                }
            }
            setOrder(d, refs)
        }
        return changed
    }

    /// How many connected devices an entry matches; more than one is ambiguous.
    func matchCount(_ ref: DeviceRef, in devices: [DeviceInfo], _ d: Direction) -> Int {
        devices.filter { $0.direction == d && ref.matches($0) }.count
    }
}

/// Loads and saves settings in UserDefaults.
enum SettingsStore {
    private static let key = "doctorSettings.v1"

    static func load(_ defaults: UserDefaults = .standard) -> DoctorSettings {
        guard let data = defaults.data(forKey: key),
              let s = try? JSONDecoder().decode(DoctorSettings.self, from: data) else { return .defaults }
        return s
    }

    static func save(_ settings: DoctorSettings, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: key) }
    }
}
