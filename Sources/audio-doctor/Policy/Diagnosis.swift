import Foundation

/// A one-click fix the app can offer next to a finding.
enum FixAction: Equatable {
    case moveMicOff(DeviceInfo)
    case restoreStereo(DeviceInfo)
    case reconnectPaired(name: String, address: String?)
    case resumeHealing(Direction)
    case holdHealing(Direction)
    case keepCurrent(Direction)
    case clearOverride(Direction)
    case enable
    case fixNow
    case unmute(DeviceInfo)
    case setVolume(DeviceInfo, Float)
    case addToList(DeviceInfo)
    case openLink(SystemLink)
    case openApp(bundleID: String, name: String)
    case dismiss(String)

    var label: String {
        switch self {
        case .moveMicOff: return "Use another mic"
        case .restoreStereo: return "Reconnect headset"
        case .reconnectPaired: return "Reconnect"
        case .resumeHealing: return "Resume"
        case .holdHealing: return "Stop for now"
        case .keepCurrent: return "Keep current (pin)"
        case .clearOverride: return "Back to automatic"
        case .enable: return "Turn on auto-heal"
        case .fixNow: return "Fix now"
        case .unmute: return "Unmute"
        case .setVolume(_, let v): return "Set to \(Int(v * 100))%"
        case .addToList: return "Add to list"
        case .openLink(let l): return l.title
        case .openApp(_, let name): return "Open \(name)"
        case .dismiss: return "Dismiss"
        }
    }

    /// Extra words on hover, for actions with a side effect worth knowing.
    var help: String? {
        switch self {
        case .restoreStereo: return "Reconnects the headset; audio drops about 2 s"
        case .keepCurrent: return "Pin the device it keeps switching to"
        case .holdHealing: return "Stop correcting until you press Resume"
        case .moveMicOff: return "Switch to another mic to keep the headset in stereo"
        default: return nil
        }
    }
}

enum Severity: Int, Comparable {
    case ok, info, warn, bad
    static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

/// One observation about the audio setup, worded for a person, with what to do about it.
struct Finding: Identifiable, Equatable {
    let id: String
    let severity: Severity
    let title: String
    let detail: String
    var actions: [FixAction] = []
    /// Something is in progress: the row shows a spinner where its icon goes.
    var busy = false
}

/// What the app knows beyond the raw snapshot, needed to explain things.
struct DoctorState {
    struct Pause: Equatable {
        var remaining: TimeInterval
        var held: Bool
        var keptSwitchingTo: String?
        var activeApps: [String]
    }

    var enabled = true
    var overrides: [Direction: DeviceRef] = [:]
    var paused: [Direction: Pause] = [:]
    var mutedIDs: Set<String> = []
    var unmuteFailed: Set<String> = []
    var outputVolume: Float?
    var outputVolumeSettable = true
    var inputVolume: Float?
    /// Devices macOS refused to switch to, by id, with the fallback in use.
    var refused: [String: String] = [:]
    var restoring: Set<String> = []
    /// Where each reconnect in `restoring` has got to, by device id ("Try 2 of 3").
    var restoreProgress: [String: String] = [:]
    /// Where a reconnect of the lost headset has got to; nil when none is running.
    var lostProgress: String?
    /// A headset disconnected to restore stereo that hasn't come back.
    var lostAfterRestore: (name: String, address: String?)?
    /// Headsets whose auto-reconnect was given up on.
    var gaveUpOn: [DeviceInfo] = []
    var heldForCall = false
    var secondInstance = false
    var bluetoothDenied = false
    /// One-off notices such as "your pin ended", shown until dismissed or expired.
    var notices: [Finding] = []
}

/// Turns the current state into a short, ranked list of findings.
enum Diagnosis {
    static func findings(_ snap: AudioSnapshot, settings: DoctorSettings, state: DoctorState) -> [Finding] {
        var out: [Finding] = state.notices
        let output = snap.current(.output)
        let input = snap.current(.input)

        if !state.enabled {
            out.append(Finding(id: "disabled", severity: .info, title: "Auto-heal is off",
                               detail: "Audio Doctor won't switch devices on its own. Picking a device yourself still works.",
                               actions: [.enable]))
        }
        if state.heldForCall {
            out.append(Finding(id: "callhold", severity: .info, title: "Waiting for your call to end",
                               detail: "Audio Doctor started while something was recording, so it won't move devices mid-call.",
                               actions: [.fixNow]))
        }
        if state.secondInstance {
            out.append(Finding(id: "twice", severity: .warn, title: "Another Audio Doctor is running",
                               detail: "Two copies will fight over your devices. Quit one of them."))
        }
        if !snap.clientsAvailable {
            out.append(Finding(id: "noclients", severity: .warn, title: "Can't see which apps use audio",
                               detail: "Automatic reconnects are off, and the flow view may look idle."))
        }
        if state.bluetoothDenied {
            out.append(Finding(id: "btdenied", severity: .warn, title: "No Bluetooth access",
                               detail: "Audio Doctor can't see paired devices, so it can't reconnect a headset.",
                               actions: [.openLink(.bluetoothPrivacy)]))
        }

        if output == nil {
            out.append(Finding(id: "noout", severity: .bad, title: "No output device",
                               detail: "macOS has nothing selected to play sound on. Connect a device or pick one in Sound Settings.",
                               actions: [.openLink(.sound)]))
        }
        if input == nil {
            out.append(Finding(id: "nomic", severity: .warn, title: "No microphone",
                               detail: "There's nothing to record from. Connect a mic, or open the lid if the Mac is closed.",
                               actions: [.openLink(.sound)]))
        }

        if let lost = state.lostAfterRestore, let step = state.lostProgress {
            out.append(Finding(id: "lost", severity: .info, title: "Reconnecting \(lost.name)",
                               detail: "\(step). It can take up to 50 s.", busy: true))
        } else if let lost = state.lostAfterRestore {
            out.append(Finding(id: "lost", severity: .bad, title: "\(lost.name) didn't come back",
                               detail: "It was disconnected to restore stereo and hasn't reconnected yet.",
                               actions: [.reconnectPaired(name: lost.name, address: lost.address), .openLink(.bluetooth)]))
        }

        if let o = output, o.isInCallMode {
            out.append(callModeFinding(o, input: input, snap: snap, state: state))
        } else if let o = output, let i = input, o.transport.isBluetooth, i.isSameHardware(as: o) {
            out.append(Finding(id: "btmic", severity: .warn, title: "Mic is set to \(i.name)",
                               detail: "When an app opens this mic, \(o.name) drops to call quality. Another mic keeps it in stereo.",
                               actions: [.moveMicOff(i)]))
        }
        for dev in state.gaveUpOn {
            out.append(Finding(id: "gaveup-\(dev.id)", severity: .warn, title: "Reconnecting didn't fix \(dev.name)",
                               detail: "Still in call mode. Reconnects are paused for an hour.\nAnother device, such as your phone, may have it in a call.",
                               actions: [.restoreStereo(dev), .openLink(.bluetooth)]))
        }

        for d in Direction.allCases {
            guard let p = state.paused[d] else { continue }
            if p.held {
                out.append(Finding(id: "held-\(d.rawValue)", severity: .info, title: "Auto-heal stopped for \(d.rawValue)",
                                   detail: "You stopped it. Devices here change only when you pick one.",
                                   actions: [.resumeHealing(d)]))
                continue
            }
            let target = p.keptSwitchingTo.map { " to \($0)" } ?? ""
            let apps = p.activeApps.isEmpty ? "" : "\nApps using audio: \(p.activeApps.joined(separator: ", "))."
            out.append(Finding(id: "paused-\(d.rawValue)", severity: .warn,
                               title: "Auto-heal paused for \(d.rawValue)",
                               detail: "Something kept switching it back\(target). Paused for \(duration(p.remaining)).\(apps)",
                               actions: [.keepCurrent(d), .holdHealing(d), .resumeHealing(d)]))
        }

        for (id, fallback) in state.refused.sorted(by: { $0.key < $1.key }) {
            let name = snap.devices.first { $0.id == id }?.name ?? "a device"
            out.append(Finding(id: "refused-\(id)", severity: .warn, title: "macOS won't switch to \(name)",
                               detail: "Using \(fallback) for now and trying again in a minute. The device may be busy or still connecting.",
                               actions: [.openLink(.sound)]))
        }

        for d in Direction.allCases {
            guard let ref = state.overrides[d] else { continue }
            out.append(Finding(id: "override-\(d.rawValue)", severity: .info, title: "\(d.label) pinned to \(ref.name)",
                               detail: "Pinned because it was picked by hand. It goes back to automatic when it disconnects.",
                               actions: [.clearOverride(d)]))
        }

        for dev in [output, input].compactMap({ $0 }) where state.mutedIDs.contains(dev.id) {
            let cantUnmute = state.unmuteFailed.contains(dev.id)
            // Muting is somebody's choice, so it is named and never coloured.
            out.append(Finding(id: "muted-\(dev.id)", severity: .info, title: "\(dev.name) is muted",
                               detail: cantUnmute ? "It can't be unmuted from here. Use the device's own button or Sound Settings."
                                   : "The \(dev.direction.rawValue) is muted at the system level.",
                               actions: cantUnmute ? [.openLink(.sound)] : [.unmute(dev)]))
        }
        if let v = state.outputVolume, v < 0.02, let o = output, !state.mutedIDs.contains(o.id) {
            out.append(Finding(id: "silent", severity: .info, title: "Output volume is at zero",
                               detail: state.outputVolumeSettable ? "\(o.name) is selected but turned all the way down."
                                   : "\(o.name) is turned all the way down. Turn it up on the device itself.",
                               actions: state.outputVolumeSettable ? [.setVolume(o, 0.5)] : []))
        }
        if let v = state.inputVolume, v < 0.02, let i = input, !state.mutedIDs.contains(i.id) {
            out.append(Finding(id: "micsilent", severity: .warn, title: "Mic input volume is at zero",
                               detail: "\(i.name) will record silence. Raise its input level.",
                               actions: [.setVolume(i, 0.75)]))
        }

        for d in Direction.allCases {
            for dev in snap.devices(d) where settings.rank(of: dev) == nil && !settings.isHidden(dev) && !dev.isVirtual {
                out.append(Finding(id: "unlisted-\(dev.id)", severity: .info, title: "\(dev.name) isn't on your \(d.rawValue) list",
                                   detail: "It's connected but will never be chosen automatically.",
                                   actions: [.addToList(dev), .dismiss("unlisted-\(dev.id)")]))
            }
            for ref in settings.order(d) where settings.matchCount(ref, in: snap.devices, d) > 1 {
                out.append(Finding(id: "ambiguous-\(d.rawValue)-\(ref.name)", severity: .info,
                                   title: "Two devices are called \(ref.name)",
                                   detail: "Both count as the same list entry. Rename one in Bluetooth settings to tell them apart.",
                                   actions: [.openLink(.bluetooth)]))
            }
        }

        let serious = out.contains { $0.severity >= .warn }
        if !serious, output != nil, input != nil {
            out.append(Finding(id: "ok", severity: .ok, title: "Audio looks healthy", detail: summary(snap)))
        }
        return out.sorted { $0.severity > $1.severity }
    }

    /// The headset is in call mode: say why as precisely as the evidence
    /// allows, and offer only actions that are safe for that cause.
    private static func callModeFinding(_ o: DeviceInfo, input: DeviceInfo?, snap: AudioSnapshot, state: DoctorState) -> Finding {
        let title = "\(o.name) is in call mode"
        if state.restoring.contains(o.id) {
            let step = state.restoreProgress[o.id] ?? "Disconnecting"
            return Finding(id: "callmode", severity: .info, title: "Reconnecting \(o.name)",
                           detail: "\(step). Audio drops while it reconnects, and it can take up to a minute.", busy: true)
        }
        let recorders = snap.recorders(onHardwareOf: o).filter { !$0.isSelf }
        if !recorders.isEmpty {
            let names = list(recorders.map(\.name))
            if let i = input, i.isSameHardware(as: o) {
                // A call is running and the headset does what headsets do: amber. Red is for one that is stuck.
                return Finding(id: "callmode", severity: .warn, title: title,
                               detail: "\(names) \(recorders.count == 1 ? "is" : "are") using its mic.",
                               actions: [.moveMicOff(i)])
            }
            // The app picked the headset mic itself; only the app can let go.
            let app = recorders[0]
            var actions: [FixAction] = []
            if let b = app.bundleID { actions.append(.openApp(bundleID: b, name: app.name)) }
            return Finding(id: "callmode", severity: .warn, title: title,
                           detail: "\(names) chose its mic. Change the mic in that app.",
                           actions: actions)
        }
        if snap.headsetMicOpen(o) || snap.virtualInputRunning || !snap.clientsAvailable {
            return Finding(id: "callmode", severity: .bad, title: title,
                           detail: "An unnamed app is recording, often Zoom or Teams.",
                           actions: input.map { $0.isSameHardware(as: o) } == true ? [.moveMicOff(input!)] : [.openLink(.sound)])
        }
        return Finding(id: "callmode", severity: .bad, title: title,
                       detail: "No app here is recording. Stuck, or in a call on another device.",
                       actions: [.restoreStereo(o)])
    }

    /// One line describing the route, for the healthy state and tooltips.
    static func summary(_ snap: AudioSnapshot) -> String {
        guard let o = snap.current(.output) else { return "No output device." }
        let i = snap.current(.input)?.name ?? "no mic"
        return "Playing on \(o.name) (\(o.formatLabel)). Mic: \(i)."
    }

    /// The state in a few words: the one thing there is to know by its name, or how many there are.
    static func headline(_ findings: [Finding]) -> String {
        let worst = worst(findings), issues = findings.filter { $0.severity >= .warn }.count
        return issues > 1 ? "\(issues) issues" : worst == .ok ? "Healthy" : findings.first { $0.severity == worst }?.title ?? "Healthy"
    }

    static func worst(_ findings: [Finding]) -> Severity {
        findings.map(\.severity).max() ?? .ok
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        return s < 90 ? "\(s) s" : "\(s / 60) min"
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 2 ? names.joined(separator: " and ")
            : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
