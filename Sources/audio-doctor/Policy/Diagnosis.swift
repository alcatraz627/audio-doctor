import Foundation

/// A one-click fix the app can offer next to a finding.
enum FixAction: Equatable {
    /// Switch to this device by hand, which pins it unless it is the automatic choice.
    case use(DeviceInfo)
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
        case .use(let dev): return "Use \(dev.name)"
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

    /// The picture beside the words.
    var symbol: String {
        switch self {
        case .use(let dev): return dev.direction == .output ? "speaker.wave.2" : "mic"
        case .restoreStereo, .reconnectPaired: return "arrow.triangle.2.circlepath"
        case .resumeHealing, .enable: return "play.fill"
        case .holdHealing: return "pause.fill"
        case .keepCurrent: return "pin"
        case .clearOverride: return "arrow.uturn.backward"
        case .fixNow: return "bandage"
        case .unmute, .setVolume: return "speaker.wave.2"
        case .addToList: return "plus"
        case .openLink(let l): return l.symbol
        case .openApp: return "arrow.up.forward.app"
        case .dismiss: return "xmark"
        }
    }

    /// Extra words on hover, for actions with a side effect worth knowing.
    var help: String? {
        switch self {
        case .restoreStereo: return "Reconnects the headset; audio drops about 2 s"
        case .keepCurrent: return "Pin the device it keeps switching to"
        case .holdHealing: return "Stop correcting until you press Resume"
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
            out.append(Finding(id: "callhold", severity: .info, title: "Waiting for recording to end",
                               detail: "Something was recording when Audio Doctor started. Devices stay put until it stops.",
                               actions: [.fixNow]))
        }
        if state.secondInstance {
            out.append(Finding(id: "twice", severity: .warn, title: "Another Audio Doctor is running",
                               detail: "Two copies will fight over your devices. Quit one of them."))
        }
        if !snap.clientsAvailable {
            out.append(Finding(id: "noclients", severity: .warn, title: Self.appsUnknown,
                               detail: "macOS isn't reporting which apps use audio. Automatic reconnects are off."))
        }
        if state.bluetoothDenied {
            out.append(Finding(id: "btdenied", severity: .warn, title: "No Bluetooth access",
                               detail: "Audio Doctor can't see paired devices, so it can't reconnect a headset.",
                               actions: [.openLink(.bluetoothPrivacy)]))
        }

        // A device that is here and only isn't picked is one press away. With nothing here at all, one finding says so.
        func another(_ d: Direction, avoiding headset: DeviceInfo? = nil) -> DeviceInfo? {
            Healer.alternative(d, devices: snap.devices, settings: settings, activeOutput: output, avoiding: headset, blocked: Set(state.refused.keys))
        }
        let spare = (out: output == nil ? another(.output) : nil, mic: input == nil ? another(.input) : nil)
        if output == nil, input == nil, spare.out == nil, spare.mic == nil {
            out.append(Finding(id: "nodevices", severity: .bad, title: "No output or microphone",
                               detail: "For sound, connect speakers or headphones.\nFor a mic, connect one, or open the lid if the Mac is closed.",
                               actions: [.openLink(.sound)]))
        } else {
            if output == nil {
                out.append(Finding(id: "noout", severity: .bad, title: "No output device",
                                   detail: spare.out == nil ? "Connect speakers or headphones."
                                       : "macOS has nothing selected to play sound on.",
                                   actions: spare.out.map { [.use($0)] } ?? [.openLink(.sound)]))
            }
            if input == nil {
                out.append(Finding(id: "nomic", severity: .warn, title: "No microphone",
                                   detail: spare.mic == nil ? "Connect a mic, or open the lid if the Mac is closed."
                                       : "macOS has no mic selected.",
                                   actions: spare.mic.map { [.use($0)] } ?? [.openLink(.sound)]))
            }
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
            out.append(callModeFinding(o, input: input, otherMic: another(.input, avoiding: o), snap: snap, state: state))
        } else if let o = output, let i = input, o.transport.isBluetooth, i.isSameHardware(as: o) {
            let mic = another(.input, avoiding: o)
            out.append(Finding(id: "btmic", severity: .warn, title: "Mic is set to \(i.name)",
                               detail: "When an app opens this mic, \(o.name) drops to call quality. "
                                   + (mic == nil ? Self.noOtherMic : "Another mic keeps it in stereo."),
                               actions: [mic.map { .use($0) } ?? .openLink(.sound)]))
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
    private static func callModeFinding(_ o: DeviceInfo, input: DeviceInfo?, otherMic: DeviceInfo?, snap: AudioSnapshot,
                                        state: DoctorState) -> Finding {
        let title = "\(o.name) is in call mode"
        if state.restoring.contains(o.id) {
            let step = state.restoreProgress[o.id] ?? "Disconnecting"
            return Finding(id: "callmode", severity: .info, title: "Reconnecting \(o.name)",
                           detail: "\(step). Audio drops while it reconnects, and it can take up to a minute.", busy: true)
        }
        // Only a mic that is here is offered by name.
        let onHeadset = input?.isSameHardware(as: o) == true
        let way: [FixAction] = [onHeadset ? otherMic.map { .use($0) } ?? .openLink(.sound) : .openLink(.sound)]
        let lack = onHeadset && otherMic == nil ? " " + Self.noOtherMic : ""
        // A mic in use puts any headset in call mode: amber. Red is for one that is stuck there.
        let recorders = snap.recorders(onHardwareOf: o).filter { !$0.isSelf }
        if !recorders.isEmpty {
            let names = list(recorders.map(\.name))
            if onHeadset {
                return Finding(id: "callmode", severity: .warn, title: title,
                               detail: "\(names) \(recorders.count == 1 ? "is" : "are") using the headset mic.\(lack)", actions: way)
            }
            // The app picked the headset mic itself; only the app can let go.
            let app = recorders[0]
            var actions: [FixAction] = []
            if let b = app.bundleID { actions.append(.openApp(bundleID: b, name: app.name)) }
            return Finding(id: "callmode", severity: .warn, title: title,
                           detail: "\(names) chose the headset mic. Change the mic in that app.",
                           actions: actions)
        }
        if snap.recorders(onHardwareOf: o).contains(where: \.isSelf) {
            return Finding(id: "callmode", severity: .warn, title: title, detail: "The sound test is using the headset mic.")
        }
        if snap.callState(o) != .stuck {
            let seen = snap.headsetMicOpen(o) || snap.virtualInputRunning
            return Finding(id: "callmode", severity: .warn, title: title,
                           detail: (seen ? "An unnamed app is recording, often Zoom or Teams." : "macOS isn't reporting which app causes it.") + lack,
                           actions: way)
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

    /// Whether the headline already says this finding's title, so what stands under it can go straight to the cause.
    static func isNamed(_ f: Finding, in findings: [Finding]) -> Bool { headline(findings) == f.title }

    static let appsUnknown = "App activity unavailable"
    static let noOtherMic = "No other mic to switch to."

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
