import Foundation

/// What the healer wants done about one direction right now.
enum HealDecision: Equatable {
    /// Leave the default alone; the string says why (shown in the log).
    case keep(String)
    case switchTo(DeviceInfo, String)
    /// A better device just appeared; give it a moment to finish connecting.
    case wait(until: Date)
}

/// Why the default device changed, as far as the app can tell.
enum ChangeCause: Equatable {
    /// The app itself made the change.
    case ours
    /// macOS switched because a device just connected or disconnected.
    case automatic
    /// Nothing connected, so someone picked a device by hand.
    case manual
}

/// Result of pressing "one step down" or "one step up" in the menu.
enum StepResult: Equatable {
    case override(DeviceInfo)
    /// Stepping up reached the top of the list: go back to automatic.
    case auto
    case none
}

/// The routing rules. Pure functions over plain values, so `--self-test` can
/// check every rule with invented devices and no audio hardware.
enum Healer {
    /// How long a newly connected device must exist before it is chosen.
    /// Bluetooth headsets bring up their speaker and mic sides a moment apart,
    /// and switching mid-handshake is a classic way to land in call mode.
    static let settleDelay: TimeInterval = 1.5

    /// Devices the app may pick for one direction, best first.
    ///
    /// Only listed, connected, unhidden devices qualify; an unlisted device is
    /// never chosen automatically. With call-mode avoidance on, the mic built
    /// into the active Bluetooth output goes to the back of the line, so it is
    /// used only when there is truly no other mic.
    static func candidates(_ direction: Direction, devices: [DeviceInfo], settings: DoctorSettings,
                           activeOutput: DeviceInfo?, blocked: Set<String> = []) -> [DeviceInfo] {
        let present = devices.filter {
            $0.direction == direction && !settings.isHidden($0) && $0.canBeDefault && !blocked.contains($0.id)
        }
        var ranked: [DeviceInfo] = []
        for ref in settings.order(direction) {
            if let d = present.first(where: { ref.matches($0) }), !ranked.contains(d) { ranked.append(d) }
        }
        guard direction == .input, settings.avoidCallMode,
              let out = activeOutput, out.transport.isBluetooth else { return ranked }
        let (headsetMics, others) = ranked.reduce(into: ([DeviceInfo](), [DeviceInfo]())) { acc, d in
            if d.isSameHardware(as: out) { acc.0.append(d) } else { acc.1.append(d) }
        }
        return others + headsetMics
    }

    /// Decide what one direction's default should be.
    ///
    /// A manual override wins while its device is connected. Otherwise the
    /// first candidate wins. When nothing listed is connected the current
    /// default is kept, whatever it is: guessing would only cause churn.
    static func decide(_ direction: Direction, devices: [DeviceInfo], current: DeviceInfo?,
                       settings: DoctorSettings, override: DeviceRef?, activeOutput: DeviceInfo?,
                       firstSeen: [String: Date], now: Date, blocked: Set<String> = []) -> HealDecision {
        let ranked = candidates(direction, devices: devices, settings: settings, activeOutput: activeOutput, blocked: blocked)
        let target: DeviceInfo
        let why: String
        if let override, let d = devices.first(where: { $0.direction == direction && override.matches($0) }) {
            target = d
            why = "manual pick"
        } else if let first = ranked.first {
            target = first
            why = "top of your \(direction.rawValue) list"
        } else {
            return .keep("nothing on your list is connected")
        }
        if let current, current.id == target.id { return .keep("already on \(target.name)") }
        if let seen = firstSeen[target.id], now.timeIntervalSince(seen) < settleDelay {
            return .wait(until: seen.addingTimeInterval(settleDelay))
        }
        return .switchTo(target, why)
    }

    /// Work out who changed the default device.
    ///
    /// macOS jumps to a headset as it connects, sometimes several seconds after
    /// the device appears, so a switch TO a device that only just arrived is
    /// always macOS. Mistaking that for a person's pick would pin the very
    /// device the person wanted to stop hijacking their audio.
    ///
    /// The other automatic case is the old default disappearing: macOS has to
    /// pick something. Any other change, even one moments after an unrelated
    /// device connected, is a person's pick of a device already present.
    static func classify(newDefaultID: UInt32, newDeviceFirstSeen: Date?, previousDefaultStillPresent: Bool,
                         lastSetByUs: (id: UInt32, at: Date)?, now: Date) -> ChangeCause {
        if let mine = lastSetByUs, mine.id == newDefaultID, now.timeIntervalSince(mine.at) < 3 { return .ours }
        if let seen = newDeviceFirstSeen, now.timeIntervalSince(seen) < 15 { return .automatic }
        if !previousDefaultStillPresent { return .automatic }
        return .manual
    }

    /// One plain sentence answering "why is it on this device?" for a direction.
    ///
    /// Shown under each device in the menu so the most common diagnosis
    /// question never needs the log: it names the rule in force and anything
    /// higher on the list that was skipped, and why.
    static func explain(_ d: Direction, devices: [DeviceInfo], current: DeviceInfo?, settings: DoctorSettings,
                        override: DeviceRef?, activeOutput: DeviceInfo?, healing: Bool, paused: Bool,
                        blocked: Set<String>) -> String {
        if !healing { return "Auto-heal is off: devices change only when you pick one." }
        if paused { return "Paused: something kept switching it back." }
        if let override, devices.contains(where: { $0.direction == d && override.matches($0) }) {
            return "Pinned by you. Back to automatic when it disconnects."
        }
        let ranked = candidates(d, devices: devices, settings: settings, activeOutput: activeOutput, blocked: blocked)
        guard let top = ranked.first else {
            return current == nil ? "Nothing connected for \(d.rawValue)."
                : "Nothing on your list is connected, so it's left as is."
        }
        guard current?.id == top.id else { return "Switching to \(top.name)" }

        // Anything listed above the winner gets one short reason.
        let live = devices.filter { $0.direction == d }
        for ref in settings.order(d) {
            if ref.matches(top) { break }
            guard let dev = live.first(where: ref.matches) else {
                return "Automatic. \(ref.name) isn't connected."
            }
            if settings.isHidden(dev) { return "Automatic. \(dev.name) is hidden, so it's skipped." }
            if blocked.contains(dev.id) { return "Automatic. macOS refused \(dev.name), retrying soon." }
            if !dev.canBeDefault { return "Automatic. \(dev.name) can't be a system default." }
            if d == .input, let out = activeOutput, dev.isSameHardware(as: out) {
                return "Automatic. \(dev.name) mic skipped to keep it in stereo."
            }
        }
        return "Automatic: top of your list."
    }

    /// What sets one device apart from the others on its list, in a few words: why it is
    /// the one in use, or why it was passed over. Nil when its place on the list says it all.
    static func standing(_ dev: DeviceInfo, devices: [DeviceInfo], current: DeviceInfo?, settings: DoctorSettings,
                         override: DeviceRef?, activeOutput: DeviceInfo?, healing: Bool) -> String? {
        let ranked = candidates(dev.direction, devices: devices, settings: settings, activeOutput: activeOutput)
        if dev.id == current?.id {
            if override?.matches(dev) == true { return "Pinned" }
            let ownMic = dev.direction == .input && activeOutput.map { $0.transport.isBluetooth && dev.isSameHardware(as: $0) } == true
            return ownMic && !ranked.contains { $0.id != dev.id } ? "No other listed mic" : nil
        }
        // Skipped for stereo is true only when that is what made another mic win.
        guard healing, override == nil, settings.avoidCallMode, let current, ranked.first?.id == current.id else { return nil }
        var plain = settings
        plain.avoidCallMode = false
        let first = candidates(dev.direction, devices: devices, settings: plain, activeOutput: activeOutput).first
        return first?.id == dev.id ? "Skipped for stereo" : nil
    }

    /// The device a one-press fix would move to: the best on the list, else any other real one
    /// that is offered. `avoiding` is a headset neither side of which will do.
    static func alternative(_ d: Direction, devices: [DeviceInfo], settings: DoctorSettings, activeOutput: DeviceInfo?,
                            avoiding headset: DeviceInfo? = nil, blocked: Set<String> = []) -> DeviceInfo? {
        let fits = { (dev: DeviceInfo) in !dev.isVirtual && !(headset.map(dev.isSameHardware) ?? false) }
        return candidates(d, devices: devices, settings: settings, activeOutput: activeOutput, blocked: blocked).first(where: fits)
            ?? devices.filter { $0.direction == d && $0.canBeDefault && !settings.isHidden($0) && !blocked.contains($0.id) && fits($0) }
                .min { $0.name < $1.name }
    }

    /// Move one place down or up the candidate list from the device in use.
    static func step(down: Bool, ranked: [DeviceInfo], current: DeviceInfo?) -> StepResult {
        guard !ranked.isEmpty else { return .none }
        guard let current, let i = ranked.firstIndex(where: { $0.id == current.id }) else {
            // On something unlisted: "down" starts at the top, "up" returns to auto.
            return down ? .override(ranked[0]) : .auto
        }
        if down { return i + 1 < ranked.count ? .override(ranked[i + 1]) : .none }
        if i == 0 { return .none }
        return i - 1 == 0 ? .auto : .override(ranked[i - 1])
    }
}

/// Stops the app from fighting something else over the default device.
///
/// If the app has had to correct the same direction too often in a short
/// window, something else (another app, a driver, macOS itself) keeps
/// changing it back. Endless tug-of-war is worse than either choice, so the
/// app backs off for a while and reports the fight instead.
struct Governor {
    static let window: TimeInterval = 20
    static let limit = 4
    static let pause: TimeInterval = 60

    static let maxPause: TimeInterval = 15 * 60

    private(set) var history: [Direction: [Date]] = [:]
    private(set) var pausedUntil: [Direction: Date] = [:]
    private var trips: [Direction: [Date]] = [:]

    func isPaused(_ d: Direction, now: Date) -> Bool {
        guard let until = pausedUntil[d] else { return false }
        return now < until
    }

    func remaining(_ d: Direction, now: Date) -> TimeInterval {
        max(0, (pausedUntil[d] ?? now).timeIntervalSince(now))
    }

    /// Record a correction. Returns true when this one tripped the pause.
    /// Each repeat trip within ten minutes doubles the pause, so a fight that
    /// keeps coming back is left alone for longer each time.
    mutating func record(_ d: Direction, now: Date) -> Bool {
        var h = (history[d] ?? []).filter { now.timeIntervalSince($0) < Self.window }
        h.append(now)
        history[d] = h
        guard h.count >= Self.limit else { return false }
        let recent = (trips[d] ?? []).filter { now.timeIntervalSince($0) < 600 }
        trips[d] = recent + [now]
        let pause = min(Self.maxPause, Self.pause * pow(2, Double(recent.count)))
        pausedUntil[d] = now.addingTimeInterval(pause)
        history[d] = []
        return true
    }

    mutating func resume(_ d: Direction) {
        pausedUntil[d] = nil
        history[d] = []
    }

    /// Stop correcting this direction until the person resumes it.
    mutating func hold(_ d: Direction, now: Date) {
        pausedUntil[d] = now.addingTimeInterval(365 * 24 * 3600)
        history[d] = []
    }
}
