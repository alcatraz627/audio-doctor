import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// The app's single doorway to the Mac's audio hardware: read the current
/// state, change the default devices and volume, and hear about changes.
///
/// Reading a snapshot is safe from any thread, and the model reads it off the
/// main thread: a Bluetooth device mid-handshake can stall a property read for
/// seconds, and that must never freeze the menu bar.
final class AudioSystem: @unchecked Sendable {
    /// Called on the main queue whenever anything audio-related changes.
    /// `deviceListChanged` is true when a device came or went.
    @MainActor var onChange: ((_ deviceListChanged: Bool) -> Void)?

    @MainActor private var deviceListeners: [AudioObjectID: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]] = [:]
    @MainActor private var systemListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    // MARK: Reading

    func snapshot() -> AudioSnapshot {
        var snap = AudioSnapshot()
        let ids = CA.array(CA.system, CA.address(kAudioHardwarePropertyDevices), of: AudioObjectID.self)
        for id in ids {
            if (CA.value(id, CA.address(kAudioDevicePropertyIsHidden), as: UInt32.self) ?? 0) != 0 { continue }
            guard let uid = CA.string(id, CA.address(kAudioDevicePropertyDeviceUID)) else { continue }
            let name = CA.string(id, CA.address(kAudioObjectPropertyName)) ?? uid
            // macOS builds a temporary aggregate to play system sounds; it isn't a device anyone chose.
            if uid.hasPrefix("CADefaultDeviceAggregate") || name.hasPrefix("CADefaultDeviceAggregate") { continue }
            // The Levels card's own hidden capture device.
            if uid.hasPrefix(LevelMonitor.hiddenDevicePrefix) { continue }
            let transport = Transport(code: CA.value(id, CA.address(kAudioDevicePropertyTransportType), as: UInt32.self) ?? 0)
            let rate = CA.value(id, CA.address(kAudioDevicePropertyNominalSampleRate), as: Float64.self) ?? 0
            let running = (CA.value(id, CA.address(kAudioDevicePropertyDeviceIsRunningSomewhere), as: UInt32.self) ?? 0) != 0
            for dir in Direction.allCases {
                let ch = CA.channelCount(id, scope: dir.scope)
                guard ch > 0 else { continue }
                let canDefault = (CA.value(id, CA.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, dir.scope), as: UInt32.self) ?? 1) != 0
                snap.devices.append(DeviceInfo(objectID: id, uid: uid, name: name, direction: dir,
                                               transport: transport, channels: ch, sampleRate: rate,
                                               isRunning: running, canBeDefault: canDefault))
            }
        }
        snap.defaultOutputID = CA.value(CA.system, CA.address(kAudioHardwarePropertyDefaultOutputDevice), as: AudioObjectID.self) ?? 0
        snap.defaultInputID = CA.value(CA.system, CA.address(kAudioHardwarePropertyDefaultInputDevice), as: AudioObjectID.self) ?? 0
        let using = Self.processes()
        snap.clientsAvailable = using != nil
        snap.clients = clients(using ?? [])
        snap.takenAt = Date()
        return snap
    }

    /// Every process macOS knows to use sound, or nil when it won't say. Nil is not "nobody".
    static func processes(of object: AudioObjectID = CA.system) -> [AudioObjectID]? {
        CA.list(object, CA.address(kAudioHardwarePropertyProcessObjectList), of: AudioObjectID.self)
    }

    /// Apps that are playing or recording right now, one entry per app.
    ///
    /// macOS reports audio per process, and browsers and Electron apps play
    /// from helper processes ("Google Chrome Helper (Renderer)"), so helpers
    /// are folded into their app before anything is shown.
    private func clients(_ objs: [AudioObjectID]) -> [ClientInfo] {
        let me = getpid()
        var byApp: [String: ClientInfo] = [:]
        for obj in objs {
            let playing = (CA.value(obj, CA.address(kAudioProcessPropertyIsRunningOutput), as: UInt32.self) ?? 0) != 0
            let recording = (CA.value(obj, CA.address(kAudioProcessPropertyIsRunningInput), as: UInt32.self) ?? 0) != 0
            guard playing || recording else { continue }
            let pid = CA.value(obj, CA.address(kAudioProcessPropertyPID), as: pid_t.self) ?? -1
            let bundle = CA.string(obj, CA.address(kAudioProcessPropertyBundleID))
            let outs = CA.array(obj, CA.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput), of: AudioObjectID.self)
            let ins = CA.array(obj, CA.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput), of: AudioObjectID.self)
            let isSelf = pid == me
            let procName = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? bundle?.split(separator: ".").last.map(String.init) ?? ""
            let isSystem = (bundle.map(Self.systemSoundBundles.contains) ?? false)
                || procName.lowercased().contains("systemsound") || bundle?.lowercased().contains("systemsound") == true
            let (key, name) = isSelf ? ("self", "Audio Doctor (test)")
                : isSystem ? ("system", "System sounds")
                : Self.appIdentity(pid: pid, bundleID: bundle)
            if let prev = byApp[key] {
                byApp[key] = ClientInfo(pid: prev.pid, bundleID: prev.bundleID, name: prev.name,
                                        outputDeviceIDs: Array(Set(prev.outputDeviceIDs + outs)),
                                        inputDeviceIDs: Array(Set(prev.inputDeviceIDs + ins)),
                                        isPlaying: prev.isPlaying || playing, isRecording: prev.isRecording || recording,
                                        isSelf: isSelf, isSystem: isSystem)
            } else {
                byApp[key] = ClientInfo(pid: pid, bundleID: bundle, name: name, outputDeviceIDs: outs, inputDeviceIDs: ins,
                                        isPlaying: playing, isRecording: recording, isSelf: isSelf, isSystem: isSystem)
            }
        }
        return byApp.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// macOS processes that only make interface sounds (volume clicks, alerts).
    static let systemSoundBundles: Set<String> = [
        "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.notificationcenterui",
        "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent", "com.apple.loginwindow",
    ]

    /// A grouping key and a human name for a process. Helper bundles like
    /// "com.google.Chrome.helper.renderer" belong to "com.google.Chrome".
    static func appIdentity(pid: pid_t, bundleID: String?) -> (key: String, name: String) {
        var key = bundleID ?? "pid-\(pid)"
        if let r = key.range(of: ".helper", options: .caseInsensitive) { key = String(key[..<r.lowerBound]) }
        if key.hasPrefix("com.apple.WebKit") { return ("com.apple.WebKit", "Web content (Safari)") }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: key).first, let n = app.localizedName {
            return (key, n)
        }
        var name = NSRunningApplication(processIdentifier: pid)?.localizedName
            ?? bundleID?.split(separator: ".").last.map(String.init)
            ?? "pid \(pid)"
        if let r = name.range(of: " Helper") { name = String(name[..<r.lowerBound]) }
        return (key, name)
    }

    // MARK: Changing

    @discardableResult
    func setDefault(_ device: DeviceInfo, alsoAlerts: Bool) -> Bool {
        let ok = CA.set(CA.system, CA.address(device.direction.defaultSelector), device.objectID) == noErr
        if ok, alsoAlerts, device.direction == .output {
            CA.set(CA.system, CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice), device.objectID)
        }
        return ok
    }

    private func volumeAddress(_ device: DeviceInfo) -> AudioObjectPropertyAddress {
        CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, device.direction.scope)
    }

    func volume(_ device: DeviceInfo) -> Float? {
        CA.value(device.objectID, volumeAddress(device), as: Float32.self).flatMap(Self.usable)
    }

    /// A volume from 0 to 1. A driver can answer with something that is no number,
    /// which would end the app when it is written as a percentage.
    static func usable(_ raw: Float) -> Float? { raw.isFinite ? max(0, min(1, raw)) : nil }

    /// False when the device only takes volume from its own buttons.
    func volumeSettable(_ device: DeviceInfo) -> Bool {
        CA.settable(device.objectID, volumeAddress(device))
    }

    @discardableResult
    func setVolume(_ device: DeviceInfo, _ value: Float) -> Bool {
        let addr = volumeAddress(device)
        guard CA.settable(device.objectID, addr) else { return false }
        return CA.set(device.objectID, addr, Float32(max(0, min(1, value)))) == noErr
    }

    func isMuted(_ device: DeviceInfo) -> Bool {
        (CA.value(device.objectID, CA.address(kAudioDevicePropertyMute, device.direction.scope), as: UInt32.self) ?? 0) != 0
    }

    /// Returns false when the mute can't be changed from here.
    @discardableResult
    func setMuted(_ device: DeviceInfo, _ muted: Bool) -> Bool {
        let addr = CA.address(kAudioDevicePropertyMute, device.direction.scope)
        guard CA.settable(device.objectID, addr) else { return false }
        return CA.set(device.objectID, addr, UInt32(muted ? 1 : 0)) == noErr
    }

    // MARK: Listening

    /// Subscribe to system-wide changes (devices, defaults, which apps use
    /// audio) and to per-device format, volume and mute changes. Per-device
    /// listeners are rebuilt whenever the device list changes.
    @MainActor
    func startListening() {
        let selectors: [(AudioObjectPropertySelector, Bool)] = [
            (kAudioHardwarePropertyDevices, true),
            (kAudioHardwarePropertyDefaultOutputDevice, false),
            (kAudioHardwarePropertyDefaultInputDevice, false),
            (kAudioHardwarePropertyDefaultSystemOutputDevice, false),
            (kAudioHardwarePropertyProcessObjectList, false),
        ]
        for (sel, isDeviceList) in selectors {
            var addr = CA.address(sel)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated {
                    if isDeviceList { self?.rebuildDeviceListeners() }
                    self?.onChange?(isDeviceList)
                }
            }
            if AudioObjectAddPropertyListenerBlock(CA.system, &addr, DispatchQueue.main, block) == noErr {
                systemListeners.append((addr, block))
            }
        }
        rebuildDeviceListeners()
    }

    @MainActor
    private func rebuildDeviceListeners() {
        for (id, list) in deviceListeners {
            for (addr, block) in list {
                var a = addr
                AudioObjectRemovePropertyListenerBlock(id, &a, DispatchQueue.main, block)
            }
        }
        deviceListeners.removeAll()
        let ids = CA.array(CA.system, CA.address(kAudioHardwarePropertyDevices), of: AudioObjectID.self)
        var watched: [AudioObjectPropertyAddress] = [
            CA.address(kAudioDevicePropertyNominalSampleRate),
            CA.address(kAudioDevicePropertyDeviceIsRunningSomewhere),
        ]
        for scope in [kAudioObjectPropertyScopeOutput, kAudioObjectPropertyScopeInput] {
            watched.append(CA.address(kAudioDevicePropertyStreamConfiguration, scope))
            watched.append(CA.address(kAudioDevicePropertyMute, scope))
            watched.append(CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope))
        }
        for id in ids {
            for addr in watched where CA.has(id, addr) {
                var a = addr
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.onChange?(false) }
                }
                if AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, block) == noErr {
                    deviceListeners[id, default: []].append((addr, block))
                }
            }
        }
    }
}
