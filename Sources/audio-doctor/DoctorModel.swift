import AppKit
import Combine
@preconcurrency import Dispatch
import Foundation
import os
import ServiceManagement

/// One line in the activity log: what happened and what the app did about it.
struct LogEntry: Identifiable {
    enum Kind: String, CaseIterable {
        case device, route, app, quality, healed, warning, info

        var label: String {
            switch self {
            case .device: return "Devices"
            case .route: return "Switches"
            case .app: return "Apps"
            case .quality: return "Quality"
            case .healed: return "Auto-healed"
            case .warning: return "Warnings"
            case .info: return "General"
            }
        }

        var symbol: String {
            switch self {
            case .device: return "cable.connector"
            case .route: return "arrow.triangle.swap"
            case .app: return "app.badge"
            case .quality: return "waveform"
            case .healed: return "bandage.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .info: return "circle.fill"
            }
        }

        /// Kinds that explain problems are kept longest when the log trims.
        var important: Bool { self == .healed || self == .warning || self == .route || self == .quality }
    }

    let id = UUID()
    let at: Date
    let kind: Kind
    let text: String
}

/// The audio route at one moment, kept for the activity timeline.
struct HistorySample: Identifiable {
    var id: Date { at }
    let at: Date
    let output: DeviceInfo?
    /// The Mac's own mic. An app can record from another one: see `recordedFrom`.
    let input: DeviceInfo?
    let playing: [String]
    let recording: [String]
    /// The mics that apps were really recording from.
    var recordedFrom: [DeviceInfo] = []
    /// False when macOS would not say which apps used sound.
    var appsKnown = true
    /// The output was a headset left in call mode with nothing recording.
    var stuck = false
    /// The Mac was asleep from here until the next sample.
    var gap = false

    /// The mics to show: those being recorded from, or the one an app would get.
    var mics: [DeviceInfo] { recordedFrom.isEmpty ? input.map { [$0] } ?? [] : recordedFrom }

    func sameRoute(as o: HistorySample) -> Bool {
        output == o.output && input == o.input && playing == o.playing && recording == o.recording
            && recordedFrom == o.recordedFrom && appsKnown == o.appsKnown && stuck == o.stuck && gap == o.gap
    }
}

extension HistorySample {
    init(_ snap: AudioSnapshot, at: Date) {
        let recorders = snap.clients.filter { $0.isRecording && $0.isNotable }
        let from = Set(recorders.flatMap { snap.devices(of: $0, .input) }.map(\.id))
        self.init(at: at, output: snap.current(.output), input: snap.current(.input),
                  playing: snap.clients.filter { $0.isPlaying && $0.isNotable }.map(\.name), recording: recorders.map(\.name),
                  recordedFrom: snap.devices(.input).filter { from.contains($0.id) },
                  appsKnown: snap.clientsAvailable, stuck: snap.current(.output).flatMap(snap.callState) == .stuck)
    }
}

/// The app's brain: watches the audio system, applies your preferences, and
/// publishes everything the menu, hover card, and Doctor window show.
///
/// Every change notification and a 2-second poll funnel into `refresh`, which
/// reads the hardware off the main thread, works out who changed what, heals,
/// and re-diagnoses. The poll exists because macOS has no notification for
/// "an app started using the mic", which is exactly the moment call mode begins.
@MainActor
final class DoctorModel: ObservableObject {
    @Published private(set) var snapshot = AudioSnapshot()
    @Published private(set) var findings: [Finding] = []
    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var history: [HistorySample] = []
    @Published private(set) var overrides: [Direction: DeviceRef] = [:]
    @Published private(set) var outputVolume: Float?
    @Published private(set) var outputVolumeSettable = true
    @Published private(set) var outputMuted = false
    @Published private(set) var restoring: Set<String> = []
    /// One sentence per direction answering "why is it on this device?".
    @Published private(set) var explanations: [Direction: String] = [:]
    /// The most recent automatic correction, for the hover card.
    @Published private(set) var lastHeal: (text: String, at: Date)?
    /// A short message shown for a few seconds, replacing beeps.
    @Published private(set) var toast: String?
    /// The finding whose button led to `toast`, so it is said there.
    private(set) var toastFrom: String?
    private var pressing: String?
    /// True while a hardware read is taking unusually long.
    @Published private(set) var slowRead = false
    /// True once a read has run for 10 s with no answer, so the screens can say what to do.
    @Published private(set) var readStuck = false
    @Published var settings: DoctorSettings {
        didSet {
            guard settings != oldValue, !posed else { return }   // a posed desk is never saved over the real lists
            SettingsStore.save(settings)
            scheduleRefresh()
        }
    }

    /// `--observe` at launch: watch and diagnose, never change devices,
    /// whatever the saved switch says or which button is pressed.
    let observeOnly: Bool

    /// How much history the timeline keeps.
    static let historyWindow: TimeInterval = 10 * 60
    /// How long a pinned device may vanish (a Bluetooth blip) before the pin ends.
    static let pinGrace: TimeInterval = 10
    /// Settle time after waking from sleep before anything is corrected.
    static let wakeSettle: TimeInterval = 10

    /// When the devices were last read. Not published: nothing is drawn again just because time passed.
    private(set) var readAt = Date.distantPast

    private let audio = AudioSystem()
    private let readQueue = DispatchQueue(label: "audio-doctor.read", qos: .userInitiated)
    private var reading = false
    private var readAgain = false
    private var pendingDeviceListChange = false
    private var refreshScheduled = false
    private var pollTimer: Timer?
    private var wakeTimer: Timer?
    private var slowTimer: Timer?
    private var started = false

    private var governor = Governor()
    private var firstSeen: [String: Date] = [:]
    private var lastSetByUs: [Direction: (id: UInt32, at: Date)] = [:]
    private var pinMissingSince: [Direction: Date] = [:]
    private var pauseInfo: [Direction: (to: String?, apps: [String])] = [:]
    private var held: Set<Direction> = []

    /// Devices macOS refused to switch to: id → (failures, blocked until, fallback name).
    private var refusals: [String: (count: Int, until: Date, fallback: String)] = [:]

    // Call-mode bookkeeping for safe automatic reconnects.
    private var callModeSawMacRecorder: Set<String> = []
    private var callModeQuietSince: [String: Date] = [:]
    private var restoreAttempts: [String: [Date]] = [:]
    private var gaveUp: [String: (device: DeviceInfo, until: Date)] = [:]
    private var lostAfterRestore: (name: String, address: String?)?
    private var restoringDevices: [String: DeviceInfo] = [:]
    private var restoreProgress: [String: String] = [:]
    private var lostProgress: String?

    private var testActive = false
    private var suppressRestoreUntil = Date.distantPast
    private var heldForCall = false
    private var asleep = false
    private var wakeSettleUntil = Date.distantPast
    private var notices: [String: (finding: Finding, until: Date)] = [:]
    private var dismissed: Set<String> = []
    private var unmuteFailed: Set<String> = []
    private var pendingAppStarts: [String: (entryID: UUID, at: Date)] = [:]
    private var toastWork: DispatchWorkItem?
    private var lastInstanceCheck = Date.distantPast
    private var secondInstance = false

    private let logger = Logger(subsystem: "dev.audio-doctor.menubar", category: "healer")
    private lazy var logFile: FileHandle? = Self.openLogFile()

    init(observeOnly: Bool) {
        self.observeOnly = observeOnly
        self.settings = SettingsStore.load()
    }

    var isHealing: Bool { settings.enabled && !observeOnly }

    /// False until the first read of the devices has landed, so screens say "Checking" and not "None".
    var hasRead: Bool { snapshot.takenAt != .distantPast }

    /// Set by `--capture` so the read-wait flags stay as posed and no poll resets them.
    private var posed = false

    /// For `--capture` renders only: show the screens as they look during a slow or stuck read.
    func poseForCapture(slowRead: Bool, readStuck: Bool) {
        posed = true
        self.slowRead = slowRead
        self.readStuck = readStuck
    }

    /// For `--capture` renders only: a desk of made-up devices, apps and events, so every
    /// state can be looked at without owning the headset or starting a call.
    func poseForCapture(_ scene: Scene) {
        posed = true
        settings = scene.settings
        snapshot = scene.snapshot
        readAt = Date()
        snapshot.clients.forEach { AppIcon.remember($0) }
        history = scene.history
        log = scene.log
        overrides = scene.overrides
        (outputVolume, outputVolumeSettable, outputMuted) = (scene.volume, scene.volume != nil, false)
        lastHeal = scene.lastHeal
        for d in Direction.allCases {
            explanations[d] = Healer.explain(d, devices: snapshot.devices, current: snapshot.current(d), settings: settings,
                                             override: overrides[d], activeOutput: snapshot.current(.output), healing: true,
                                             paused: false, blocked: [])
        }
        var state = DoctorState()
        state.overrides = overrides
        findings = Diagnosis.findings(snapshot, settings: settings, state: state).sorted { $0.severity > $1.severity }
    }

    /// What to do when a read never returns.
    static let stuckReadAdvice = "Can't read audio devices. Reconnect any USB or Bluetooth device that just changed, then quit and reopen Audio Doctor"

    func start() {
        guard !started else { return }
        started = true
        audio.onChange = { [weak self] listChanged in
            guard let self else { return }
            if listChanged { self.pendingDeviceListChange = true }
            self.scheduleRefresh()
        }
        audio.startListening()
        // Common run-loop mode, so polling continues while a menu is open or a view scrolls.
        let poll = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        poll.tolerance = 0.4
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        // Coming back from System Settings, Launch at login may have been allowed there.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        note(.info, observeOnly ? "Started in observe-only mode" : "Started")
        refresh()
    }

    /// The sound tester reports in here; healing holds still while it runs.
    func testerActive(_ active: Bool) {
        testActive = active
        if snapshot.isTesting != active { snapshot.isTesting = active }
        if !active { suppressRestoreUntil = Date().addingTimeInterval(30) }
    }

    // MARK: The refresh loop

    /// Coalesce bursts of notifications (a headset connecting fires a dozen)
    /// into one refresh shortly after the burst.
    func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshScheduled = false
                self?.refresh()
            }
        }
    }

    /// Read the hardware on a background queue, then apply on the main thread.
    /// Overlapping requests collapse into one follow-up read.
    func refresh() {
        guard !asleep, !posed else { return }
        if reading { readAgain = true; return }
        reading = true
        let started = Date()
        watchRead(since: started)
        let audio = self.audio
        readQueue.async { [weak self] in
            let snap = audio.snapshot()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.slowTimer?.invalidate()
                    self.slowTimer = nil
                    self.set(\.slowRead, false)
                    self.set(\.readStuck, false)
                    if Date().timeIntervalSince(started) > 2 {
                        self.note(.warning, "Reading audio devices took \(Int(Date().timeIntervalSince(started))) s; a device may be misbehaving")
                    }
                    self.apply(snap)
                    self.reading = false
                    if self.readAgain {
                        self.readAgain = false
                        self.refresh()
                    }
                }
            }
        }
    }

    /// Say when a read is slow, and later when it is stuck. A timer that is
    /// stopped never fires, where a cancelled block still wakes the app.
    private func watchRead(since started: Date) {
        slowTimer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.set(\.slowRead, true)
                if Date().timeIntervalSince(started) >= 10 { self.set(\.readStuck, true) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        slowTimer = t
    }

    /// Set something the screens watch, only when it is different. Setting a published
    /// value redraws every open screen, and a read every two seconds rarely finds a change.
    private func set<V: Equatable>(_ key: ReferenceWritableKeyPath<DoctorModel, V>, _ value: V) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    private func apply(_ fresh: AudioSnapshot) {
        let now = Date()
        let previous = snapshot
        var snap = fresh
        let listChanged = pendingDeviceListChange
        pendingDeviceListChange = false
        let isFirst = previous.takenAt == .distantPast

        var learned = settings
        if learned.learn(from: snap.devices) { settings = learned }
        trackArrivals(previous: previous, current: snap, now: now)
        dropVanishedPins(snap, now: now)
        if isFirst {
            if snap.anyoneRecording && !observeOnly && settings.enabled {
                heldForCall = true
                note(.info, "Started while something was recording, so devices stay put until it stops")
            }
        } else {
            if listChanged { logDeviceListChange(previous: previous, current: snap) }
            for d in Direction.allCases { noticeDefaultChange(d, previous: previous, current: snap, now: now) }
            logAppAndQualityChanges(previous: previous, current: snap, now: now)
        }
        if heldForCall, !snap.anyoneRecording {
            heldForCall = false
            note(.info, "Recording ended; back to keeping devices on your list")
        }
        if let lost = lostAfterRestore, snap.devices.contains(where: { $0.name == lost.name }) {
            lostAfterRestore = nil
            note(.healed, "\(lost.name) is back")
        }
        refusals = refusals.filter { $0.value.until > now }
        gaveUp = gaveUp.filter { $0.value.until > now }
        notices = notices.filter { $0.value.until > now }

        if canHeal(now: now) {
            heal(&snap, now: now)
        }
        readAt = snap.takenAt
        snap.isTesting = testActive
        if isFirst || !snap.sameContent(as: snapshot) { snapshot = snap }
        readVolume(snap)
        recordHistory(snap, now: now)
        trackCallMode(snap, now: now)
        if canHeal(now: now) { autoRestoreStereo(snap, now: now) }
        checkSecondInstance(now: now)
        updateExplanations(now: now)
        updateFindings(now: now)
    }

    private func canHeal(now: Date) -> Bool {
        isHealing && !testActive && !heldForCall && now >= wakeSettleUntil
    }

    private func readVolume(_ snap: AudioSnapshot) {
        guard let out = snap.current(.output) else {
            set(\.outputVolume, nil)
            return
        }
        set(\.outputVolume, audio.volume(out))
        set(\.outputVolumeSettable, audio.volumeSettable(out))
        set(\.outputMuted, audio.isMuted(out))
    }

    private func trackArrivals(previous: AudioSnapshot, current: AudioSnapshot, now: Date) {
        let ids = Set(current.devices.map(\.id))
        firstSeen = firstSeen.filter { ids.contains($0.key) }
        // Devices present at launch count as long settled.
        let arrivedAt = previous.takenAt == .distantPast ? Date.distantPast : now
        for id in ids where firstSeen[id] == nil { firstSeen[id] = arrivedAt }
    }

    /// A pin ends when its device has been gone for a few seconds, not on a
    /// single blip, and never while Audio Doctor itself is reconnecting it.
    private func dropVanishedPins(_ snap: AudioSnapshot, now: Date) {
        for (d, ref) in overrides {
            if snap.devices(d).contains(where: ref.matches) || restoringDevices.values.contains(where: ref.matches) {
                pinMissingSince[d] = nil
                continue
            }
            let since = pinMissingSince[d] ?? now
            pinMissingSince[d] = since
            guard now.timeIntervalSince(since) >= Self.pinGrace else { continue }
            overrides[d] = nil
            pinMissingSince[d] = nil
            note(.route, "\(ref.name) disconnected, so your \(d.rawValue) pin ended. Back to automatic.")
            addNotice(Finding(id: "pinended-\(d.rawValue)", severity: .info, title: "Your \(d.rawValue) pin ended",
                              detail: "\(ref.name) disconnected, so Audio Doctor went back to your list.",
                              actions: [.dismiss("pinended-\(d.rawValue)")]), for: 120)
        }
    }

    /// When the default device changed since last look, work out who did it.
    /// The log words it as a judgement, because it is one.
    private func noticeDefaultChange(_ d: Direction, previous: AudioSnapshot, current: AudioSnapshot, now: Date) {
        guard let new = current.current(d), new.objectID != previous.current(d)?.objectID else { return }
        let oldStillHere = previous.current(d).map { old in current.devices(d).contains { $0.id == old.id } } ?? false
        let cause = Healer.classify(newDefaultID: new.objectID, newDeviceFirstSeen: firstSeen[new.id],
                                    previousDefaultStillPresent: oldStillHere,
                                    lastSetByUs: lastSetByUs[d], now: now)
        pauseInfo[d] = (new.name, current.clients.filter { $0.isNotable }.map(\.name))
        switch cause {
        case .ours:
            break
        case .automatic:
            note(.route, "\(d.label) moved to \(new.name) (macOS, as it connected or the old device left)")
        case .manual where now < wakeSettleUntil:
            note(.route, "\(d.label) moved to \(new.name) while waking from sleep")
        case .manual:
            if isHealing, settings.respectManualSwitches {
                overrides[d] = DeviceRef(new)
                let hidden = settings.isHidden(new) ? " It's hidden, but a hand pick wins." : ""
                note(.route, "\(d.label) changed to \(new.name) with nothing connecting, so it looks like a hand pick. Pinned.\(hidden)")
            } else {
                note(.route, "\(d.label) changed to \(new.name)")
            }
        }
    }

    private func logDeviceListChange(previous: AudioSnapshot, current: AudioSnapshot) {
        let before = Set(previous.devices.map(\.uid)), after = Set(current.devices.map(\.uid))
        let came = current.devices.filter { !before.contains($0.uid) }
        let went = previous.devices.filter { !after.contains($0.uid) }
        for name in Set(came.map(\.name)).sorted() { note(.device, "\(name) connected") }
        for name in Set(went.map(\.name)).sorted() { note(.device, "\(name) disconnected") }
    }

    /// Note apps starting or stopping sound, and a headset dropping into or
    /// out of call mode. A sound shorter than three seconds (an alert, a
    /// notification) leaves no trace, so the log keeps what matters.
    private func logAppAndQualityChanges(previous: AudioSnapshot, current: AudioSnapshot, now: Date) {
        for e in Self.appChanges(from: previous, to: current) {
            switch e {
            case .startedPlaying(let n, let on):
                pendingAppStarts[n] = (note(.app, "\(n) started playing on \(on)"), now)
            case .stoppedPlaying(let n):
                if let start = pendingAppStarts.removeValue(forKey: n), now.timeIntervalSince(start.at) < 3 {
                    log.removeAll { $0.id == start.entryID }
                } else {
                    note(.app, "\(n) stopped playing")
                }
            case .startedRecording(let n, let from): note(.app, "\(n) started using \(from)")
            case .stoppedRecording(let n): note(.app, "\(n) stopped using the mic")
            }
        }
        if let o = current.current(.output), let p = previous.current(.output), o.id == p.id {
            if o.isInCallMode && !p.isInCallMode {
                note(.quality, "\(o.name) dropped to call mode (\(o.formatLabel))")
            } else if !o.isInCallMode && p.isInCallMode {
                note(.quality, "\(o.name) back to \(o.formatLabel)")
            }
        }
    }

    enum AppChange: Equatable {
        case startedPlaying(String, on: String), stoppedPlaying(String), startedRecording(String, from: String), stoppedRecording(String)
    }

    /// Which apps started or stopped using sound between two reads, each with the device it
    /// really uses. Nothing is said across a read that could not see the apps.
    static func appChanges(from previous: AudioSnapshot, to current: AudioSnapshot) -> [AppChange] {
        guard previous.clientsAvailable, current.clientsAvailable else { return [] }
        func apps(_ s: AudioSnapshot, _ d: Direction) -> [String: ClientInfo] {
            Dictionary(s.clients.filter { $0.isNotable && (d == .output ? $0.isPlaying : $0.isRecording) }.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        }
        func device(_ c: ClientInfo, _ d: Direction) -> String {
            let names = current.devices(of: c, d).map(\.name)
            return names.isEmpty ? d == .output ? "another output" : "another mic" : names.joined(separator: " and ")
        }
        let was = (out: apps(previous, .output), mic: apps(previous, .input)), now = (out: apps(current, .output), mic: apps(current, .input))
        return now.out.keys.sorted().filter { was.out[$0] == nil }.map { .startedPlaying($0, on: device(now.out[$0]!, .output)) }
            + was.out.keys.sorted().filter { now.out[$0] == nil }.map { .stoppedPlaying($0) }
            + now.mic.keys.sorted().filter { was.mic[$0] == nil }.map { .startedRecording($0, from: device(now.mic[$0]!, .input)) }
            + was.mic.keys.sorted().filter { now.mic[$0] == nil }.map { .stoppedRecording($0) }
    }

    private func recordHistory(_ snap: AudioSnapshot, now: Date) {
        appendHistory(HistorySample(snap, at: now), now: now)
    }

    private func appendHistory(_ sample: HistorySample, now: Date) {
        if let last = history.last, last.sameRoute(as: sample) { return }
        history.append(sample)
        snapshot.clients.filter(\.isNotable).forEach { AppIcon.remember($0) }
        // Keep one sample older than the window so the timeline knows its starting state.
        let cutoff = now.addingTimeInterval(-Self.historyWindow)
        if let firstInside = history.firstIndex(where: { $0.at >= cutoff }), firstInside > 1 {
            history.removeFirst(firstInside - 1)
        }
    }

    /// Apply the policy to both directions. Output goes first because the
    /// input choice depends on which output ends up active.
    private func heal(_ snap: inout AudioSnapshot, now: Date) {
        var activeOutput = snap.current(.output)
        let blocked = Set(refusals.keys)
        var switched = false
        for d in Direction.allCases {
            if governor.isPaused(d, now: now) { continue }
            let decision = Healer.decide(d, devices: snap.devices, current: snap.current(d), settings: settings,
                                         override: overrides[d], activeOutput: activeOutput,
                                         firstSeen: firstSeen, now: now, blocked: blocked)
            switch decision {
            case .keep:
                break
            case .wait(let until):
                wake(at: until)
            case .switchTo(let target, let why):
                let from = snap.current(d)?.name ?? "nothing"
                guard audio.setDefault(target, alsoAlerts: settings.alertsFollowOutput) else {
                    refused(target, fallback: from, now: now)
                    continue
                }
                refusals[target.id] = nil
                switched = true
                lastSetByUs[d] = (target.objectID, now)
                // Reflect the change now rather than re-reading the hardware synchronously.
                if d == .output { snap.defaultOutputID = target.objectID; activeOutput = target }
                else { snap.defaultInputID = target.objectID }
                let text = "\(d.label): \(from) → \(target.name) (\(why))"
                note(.healed, text)
                lastHeal = (text, now)
                if governor.record(d, now: now) {
                    note(.warning, "Something keeps changing the \(d.rawValue) back. Pausing for \(Diagnosis.duration(governor.remaining(d, now: now))).")
                }
            }
        }
        // Confirm with a real read shortly after; the patched snapshot is a prediction.
        if switched { scheduleRefresh() }
    }

    /// A refused switch is logged once, retried after a minute, and the
    /// next device on the list is used meanwhile.
    private func refused(_ target: DeviceInfo, fallback: String, now: Date) {
        let prev = refusals[target.id]?.count ?? 0
        let count = prev + 1
        if prev == 0 { note(.warning, "macOS refused to switch \(target.direction.rawValue) to \(target.name)") }
        let until = count >= 2 ? now.addingTimeInterval(60) : now.addingTimeInterval(4)
        refusals[target.id] = (count, until, fallback)
    }

    private func wake(at date: Date) {
        wakeTimer?.invalidate()
        let t = Timer(timeInterval: max(0.05, date.timeIntervalSinceNow + 0.05), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        wakeTimer = t
    }

    // MARK: Call mode and automatic reconnects

    /// Remember whether a Mac app was recording from the headset during this
    /// call-mode episode. Only that kind of call mode can be "stuck" in a way
    /// a reconnect fixes; call mode with no Mac recorder may be a phone call.
    private func trackCallMode(_ snap: AudioSnapshot, now: Date) {
        guard let out = snap.current(.output), out.isInCallMode else {
            callModeSawMacRecorder.removeAll()
            callModeQuietSince.removeAll()
            return
        }
        if !snap.recorders(onHardwareOf: out).filter({ $0.isNotable }).isEmpty { callModeSawMacRecorder.insert(out.id) }
    }

    /// Reconnect a headset stuck in call mode, only when that is clearly safe:
    /// a Mac app caused the call mode and has since stopped, nothing at all is
    /// recording, the app list is readable, and it hasn't failed recently.
    private func autoRestoreStereo(_ snap: AudioSnapshot, now: Date) {
        guard settings.autoRestoreStereo, now >= suppressRestoreUntil,
              let out = snap.current(.output), out.isInCallMode,
              callModeSawMacRecorder.contains(out.id),
              snap.clientsAvailable, !snap.anyoneRecording,
              gaveUp[out.id] == nil, restoringDevices[out.id] == nil else {
            callModeQuietSince.removeAll()
            return
        }
        let since = callModeQuietSince[out.id] ?? now
        callModeQuietSince[out.id] = since
        let recent = (restoreAttempts[out.id] ?? []).filter { now.timeIntervalSince($0) < 3600 }
        guard now.timeIntervalSince(since) >= 6, recent.count < 2,
              now.timeIntervalSince(recent.last ?? .distantPast) > 120 else { return }
        note(.healed, "\(out.name) stayed in call mode after the call ended. Reconnecting it to restore stereo.")
        restoreStereo(out, automatic: true)
    }

    private func checkSecondInstance(now: Date) {
        guard now.timeIntervalSince(lastInstanceCheck) > 30 else { return }
        lastInstanceCheck = now
        let ids = ["dev.audio-doctor.menubar", "dev.audio-doctor.menubar.dev"]
        let running = ids.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        secondInstance = running.count > 1
    }

    // MARK: Sleep and wake

    private func willSleep() {
        asleep = true
        callModeQuietSince.removeAll()
        appendHistory(HistorySample(at: Date(), output: nil, input: nil, playing: [], recording: [], gap: true), now: Date())
        note(.info, "Mac going to sleep")
    }

    /// Treat waking like a fresh start: devices reconnect in their own time,
    /// so nothing is judged or corrected until they have settled.
    private func didWake() {
        asleep = false
        let now = Date()
        wakeSettleUntil = now.addingTimeInterval(Self.wakeSettle)
        for id in firstSeen.keys { firstSeen[id] = now }
        note(.info, "Mac woke up; waiting \(Int(Self.wakeSettle)) s for devices to settle")
        wake(at: wakeSettleUntil)
        refresh()
    }

    // MARK: Findings and explanations

    private func updateExplanations(now: Date) {
        var e: [Direction: String] = [:]
        let blocked = Set(refusals.keys)
        for d in Direction.allCases {
            if observeOnly { e[d] = "Observe-only: watching, never changing devices."; continue }
            if heldForCall { e[d] = "Waiting for recording to end before changing anything."; continue }
            if testActive { e[d] = "Holding still while a sound test runs."; continue }
            if now < wakeSettleUntil { e[d] = "Just woke up; letting devices reconnect first."; continue }
            if held.contains(d) { e[d] = "Auto-heal stopped here until you resume it."; continue }
            e[d] = Healer.explain(d, devices: snapshot.devices, current: snapshot.current(d), settings: settings,
                                  override: overrides[d], activeOutput: snapshot.current(.output), healing: isHealing,
                                  paused: governor.isPaused(d, now: now), blocked: blocked)
        }
        set(\.explanations, e)
    }

    private func updateFindings(now: Date) {
        var s = DoctorState()
        s.enabled = isHealing
        s.overrides = overrides
        for d in Direction.allCases where governor.isPaused(d, now: now) {
            s.paused[d] = DoctorState.Pause(remaining: governor.remaining(d, now: now), held: held.contains(d),
                                            keptSwitchingTo: pauseInfo[d]?.to, activeApps: pauseInfo[d]?.apps ?? [])
        }
        let out = snapshot.current(.output), inp = snapshot.current(.input)
        // The output's mute was read a moment ago, with its volume.
        if let out, outputMuted { s.mutedIDs.insert(out.id) }
        if let inp, audio.isMuted(inp) { s.mutedIDs.insert(inp.id) }
        s.unmuteFailed = unmuteFailed
        s.outputVolume = outputVolume
        s.outputVolumeSettable = outputVolumeSettable
        s.inputVolume = inp.flatMap { audio.volume($0) }
        s.refused = refusals.mapValues(\.fallback)
        s.restoring = restoring
        s.restoreProgress = restoreProgress
        s.lostProgress = lostProgress
        s.lostAfterRestore = lostAfterRestore
        s.gaveUpOn = gaveUp.values.map(\.device)
        s.heldForCall = heldForCall
        s.secondInstance = secondInstance
        s.bluetoothDenied = Bluetooth.accessDenied
        s.notices = notices.values.map(\.finding)

        var found = Diagnosis.findings(snapshot, settings: settings, state: s).filter { !dismissed.contains($0.id) }
        if observeOnly {
            found.removeAll { $0.id == "disabled" }
            found.insert(Finding(id: "observe", severity: .info, title: "Observe-only mode",
                                 detail: "Launched with --observe: Audio Doctor watches and explains, but never changes devices."), at: 0)
            found = found.map { f in
                var f = f
                f.actions = f.actions.filter { if case .openLink = $0 { return true }; if case .dismiss = $0 { return true }; return false }
                return f
            }
        }
        set(\.findings, found.sorted { $0.severity > $1.severity })
    }

    private func addNotice(_ f: Finding, for seconds: TimeInterval) {
        dismissed.remove(f.id)
        notices[f.id] = (f, Date().addingTimeInterval(seconds))
    }

    // MARK: Log

    @discardableResult
    private func note(_ kind: LogEntry.Kind, _ text: String) -> UUID {
        logger.log("\(text, privacy: .public)")
        let entry = LogEntry(at: Date(), kind: kind, text: text)
        log.insert(entry, at: 0)
        trimLog()
        if let h = logFile, let data = "\(Self.stamp.string(from: entry.at))  [\(kind.label)] \(text)\n".data(using: .utf8) {
            // Another copy may have written since, so find the end each time.
            let end = (try? h.seekToEnd()) ?? 0
            try? h.write(contentsOf: data)
            if end > Self.logLimit {
                try? h.close()
                logFile = Self.openLogFile()
            }
        }
        return entry.id
    }

    /// Keep the log bounded, dropping chatty entries before the ones that
    /// explain problems, so an hour of music can't push out a heal.
    private func trimLog() {
        guard log.count > 500 else { return }
        if let i = log.lastIndex(where: { !$0.kind.important }) { log.remove(at: i) } else { log.removeLast() }
    }

    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        // Only the installed app writes the owner's log; a test copy keeps its own.
        .appendingPathComponent("Library/Logs/Audio Doctor/"
            + (Bundle.main.bundleIdentifier == "dev.audio-doctor.menubar" ? "activity.log" : "activity-dev.log"))

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let logLimit = 2_000_000

    /// The full log on disk, turned over at 2 MB so it never grows without bound.
    private static func openLogFile() -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > logLimit {
            let old = logURL.deletingPathExtension().appendingPathExtension("1.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: logURL, to: old)
        }
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: logURL)
        h?.seekToEndOfFile()
        return h
    }

    func showToast(_ text: String) {
        toastFrom = pressing
        toast = text
        toastWork?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.toast = nil } }
        toastWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: item)
    }

    /// Every hardware change a person can trigger passes through here, so
    /// observe-only mode holds no matter which button was pressed.
    private func allowChange(_ what: String) -> Bool {
        guard observeOnly else { return true }
        showToast("Observe-only mode: didn't \(what)")
        return false
    }

    // MARK: What the person can do

    /// Visible devices for one direction, listed ones in your order, then the rest.
    func menuDevices(_ d: Direction) -> [DeviceInfo] {
        let visible = snapshot.devices(d).filter { !settings.isHidden($0) || snapshot.current(d)?.id == $0.id }
        return visible.sorted { a, b in
            switch (settings.rank(of: a), settings.rank(of: b)) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.name < b.name
            }
        }
    }

    func ranked(_ d: Direction) -> [DeviceInfo] {
        Healer.candidates(d, devices: snapshot.devices, settings: settings, activeOutput: snapshot.current(.output),
                          blocked: Set(refusals.keys))
    }

    /// What picking this device will do, in words, for menus and tooltips.
    func pickOutcome(_ dev: DeviceInfo) -> String {
        if !isHealing { return "switch now" }
        return ranked(dev.direction).first?.id == dev.id ? "automatic choice" : "will pin"
    }

    /// Choose a device by hand. With auto-heal on it is pinned until it
    /// disconnects (unless it's the automatic choice anyway). Nothing is
    /// pinned unless macOS actually accepted the switch.
    func choose(_ device: DeviceInfo) {
        let d = device.direction
        guard allowChange("switch \(d.rawValue) to \(device.name)") else { return }
        guard audio.setDefault(device, alsoAlerts: settings.alertsFollowOutput) else {
            note(.warning, "macOS refused to switch \(d.rawValue) to \(device.name)")
            showToast("macOS refused to switch to \(device.name). It may be busy or still connecting.")
            refresh()
            return
        }
        lastSetByUs[d] = (device.objectID, Date())
        if !isHealing {
            note(.route, "Switched \(d.rawValue) to \(device.name)")
        } else if ranked(d).first?.id == device.id {
            overrides[d] = nil
            note(.route, "Picked \(device.name), the top of your list. Automatic.")
        } else {
            overrides[d] = DeviceRef(device)
            note(.route, "Pinned \(d.rawValue) to \(device.name)")
            showToast("Pinned \(device.name). It stays until it disconnects.")
        }
        governor.resume(d)
        held.remove(d)
        refresh()
    }

    /// The target of a step, for tooltips: "Switch to JBL Go 3 (pins it)".
    func stepTarget(_ d: Direction, down: Bool) -> String {
        switch Healer.step(down: down, ranked: ranked(d), current: snapshot.current(d)) {
        case .override(let dev): return "Switch to \(dev.name) (\(pickOutcome(dev)))"
        case .auto: return "Back to automatic"
        case .none: return down ? "Already at the bottom of your list" : "Already at the top of your list"
        }
    }

    func canStep(_ d: Direction, down: Bool) -> Bool {
        Healer.step(down: down, ranked: ranked(d), current: snapshot.current(d)) != .none
    }

    func step(_ d: Direction, down: Bool) {
        switch Healer.step(down: down, ranked: ranked(d), current: snapshot.current(d)) {
        case .override(let dev): choose(dev)
        case .auto: clearOverride(d)
        case .none: showToast(down ? "Already at the bottom of your list" : "Already at the top of your list")
        }
    }

    func clearOverride(_ d: Direction) {
        overrides[d] = nil
        governor.resume(d)
        held.remove(d)
        if isHealing {
            note(.route, "\(d.label) back to automatic")
        } else {
            showToast("Auto-heal is off, so nothing switches automatically.")
        }
        refresh()
    }

    /// `finding` is the one the button was on.
    func perform(_ action: FixAction, from finding: String? = nil) {
        pressing = finding
        defer { pressing = nil }
        switch action {
        case .use(let dev):
            choose(dev)
        case .restoreStereo(let dev):
            restoreStereo(dev, automatic: false)
        case .reconnectPaired(let name, let address):
            reconnectLost(name: name, address: address)
        case .resumeHealing(let d):
            governor.resume(d)
            held.remove(d)
            refresh()
        case .holdHealing(let d):
            governor.hold(d, now: Date())
            held.insert(d)
            note(.route, "Auto-heal stopped for \(d.rawValue) until you resume it")
            refresh()
        case .keepCurrent(let d):
            if let cur = snapshot.current(d) {
                overrides[d] = DeviceRef(cur)
                governor.resume(d)
                note(.route, "Kept \(cur.name) for \(d.rawValue) and pinned it")
            }
            refresh()
        case .clearOverride(let d):
            clearOverride(d)
        case .enable:
            settings.enabled = true
        case .fixNow:
            heldForCall = false
            note(.info, "Fixing now, as asked, even though something is recording")
            refresh()
        case .unmute(let dev):
            guard allowChange("unmute \(dev.name)") else { return }
            if !audio.setMuted(dev, false) {
                unmuteFailed.insert(dev.id)
                showToast("\(dev.name) can't be unmuted from here")
            }
            refresh()
        case .setVolume(let dev, let v):
            guard allowChange("change volume") else { return }
            if !audio.setVolume(dev, v) { showToast("\(dev.name) only takes volume from its own buttons") }
            refresh()
        case .addToList(let dev):
            settings.setOrder(dev.direction, settings.order(dev.direction) + [DeviceRef(dev)])
            showToast("Added \(dev.name) to the bottom of your \(dev.direction.rawValue) list")
        case .openLink(let link):
            link.open()
        case .openApp(let bundle, _):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .dismiss(let id):
            dismissed.insert(id)
            notices[id] = nil
            updateFindings(now: Date())
        }
    }

    func restoreStereo(_ dev: DeviceInfo, automatic: Bool) {
        guard allowChange("reconnect \(dev.name)"), restoringDevices[dev.id] == nil else { return }
        restoreAttempts[dev.id, default: []].append(Date())
        restoringDevices[dev.id] = dev
        restoring.insert(dev.id)
        restoreProgress[dev.id] = "Disconnecting"
        updateFindings(now: Date())
        // Re-read the world right before disconnecting: if anything started
        // recording, or the headset is no longer the output, back off.
        let audio = self.audio
        let stillSafe: @MainActor () -> Bool = {
            let snap = audio.snapshot()
            guard let out = snap.current(.output), out.id == dev.id else { return false }
            return automatic ? !snap.anyoneRecording : snap.recorders(onHardwareOf: out).isEmpty
        }
        let tries = Bluetooth.attempts
        let onAttempt: @MainActor (Int) -> Void = { [weak self] n in
            self?.restoreProgress[dev.id] = "Try \(n) of \(tries)"
            self?.updateFindings(now: Date())
        }
        Bluetooth.reconnect(name: dev.name, address: dev.bluetoothAddress, disconnectFirst: true, stillSafe: stillSafe,
                            onAttempt: onAttempt) { [weak self] result in
            guard let self else { return }
            switch result {
            case .reconnected:
                self.restoreProgress[dev.id] = "Checking that stereo came back"
                self.updateFindings(now: Date())
                self.note(.healed, "Reconnected \(dev.name); checking that stereo came back")
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                    MainActor.assumeIsolated { self?.verifyRestore(dev) }
                }
            case .failed:
                self.finishRestore(dev)
                self.lostAfterRestore = (dev.name, dev.bluetoothAddress)
                self.note(.warning, "\(dev.name) didn't reconnect after three tries")
            case .cancelled:
                self.finishRestore(dev)
                self.note(.info, "Skipped reconnecting \(dev.name): something started using it")
                self.showToast("Skipped reconnecting \(dev.name): something started using it")
            case .notIdentified:
                self.finishRestore(dev)
                let why = Bluetooth.accessDenied ? "Couldn't reconnect \(dev.name): no Bluetooth access"
                    : "Couldn't tell which paired device is \(dev.name), so left it alone"
                self.note(.warning, why)
                self.showToast(why)
            }
            self.refresh()
        }
    }

    /// Say what the reconnect actually achieved, and give up on a headset
    /// that keeps landing back in call mode.
    private func verifyRestore(_ dev: DeviceInfo) {
        finishRestore(dev)
        let snap = audio.snapshot()
        guard let now = snap.devices(.output).first(where: { $0.uid == dev.uid }) else {
            lostAfterRestore = (dev.name, dev.bluetoothAddress)
            note(.warning, "\(dev.name) hasn't come back after reconnecting")
            refresh()
            return
        }
        if now.isInCallMode {
            note(.warning, "Reconnected \(dev.name), but it's still in call mode")
            let recent = (restoreAttempts[dev.id] ?? []).filter { Date().timeIntervalSince($0) < 3600 }
            if recent.count >= 2 { gaveUp[dev.id] = (now, Date().addingTimeInterval(3600)) }
        } else {
            note(.healed, "\(dev.name) is back in \(now.formatLabel)")
        }
        refresh()
    }

    private func finishRestore(_ dev: DeviceInfo) {
        restoringDevices[dev.id] = nil
        restoring.remove(dev.id)
        restoreProgress[dev.id] = nil
    }

    private func reconnectLost(name: String, address: String?) {
        guard lostProgress == nil, allowChange("reconnect \(name)") else { return }
        lostProgress = "Starting"
        updateFindings(now: Date())
        let tries = Bluetooth.attempts
        let onAttempt: @MainActor (Int) -> Void = { [weak self] n in
            self?.lostProgress = "Try \(n) of \(tries)"
            self?.updateFindings(now: Date())
        }
        Bluetooth.reconnect(name: name, address: address, disconnectFirst: false, stillSafe: { true },
                            onAttempt: onAttempt) { [weak self] result in
            guard let self else { return }
            self.lostProgress = nil
            if result == .reconnected {
                self.note(.healed, "Reconnected \(name)")
            } else {
                self.showToast("Couldn't reconnect \(name). Try Bluetooth settings.")
            }
            self.refresh()
        }
    }

    func setOutputVolume(_ v: Float) {
        guard let out = snapshot.current(.output), !observeOnly else { return }
        audio.setVolume(out, v)
        outputVolume = audio.volume(out)
    }

    func isHidden(_ device: DeviceInfo) -> Bool { settings.isHidden(device) }

    func setHidden(_ device: DeviceInfo, _ hidden: Bool) { settings.setHidden(device, hidden, among: snapshot.devices) }

    /// Why this device is or isn't the one in use, in a few words, or nil when its rank says it.
    func standing(_ device: DeviceInfo) -> String? {
        let d = device.direction, following = posed || isHealing && !heldForCall && !governor.isPaused(d, now: Date())
        return Healer.standing(device, devices: snapshot.devices, current: snapshot.current(d), settings: settings,
                               override: overrides[d], activeOutput: snapshot.current(.output), healing: following)
    }

    /// Everything needed to understand the current state, as plain text.
    func diagnosisReport() -> String {
        var lines = ["Audio Doctor diagnosis, \(Self.stamp.string(from: Date()))", ""]
        lines.append("Auto-heal: \(isHealing ? "on" : observeOnly ? "observe-only" : "off")")
        for d in Direction.allCases {
            lines.append("\(d.label): \(snapshot.current(d)?.name ?? "none"). \(explanations[d] ?? "")")
        }
        lines.append("")
        lines.append("Findings:")
        for f in findings { lines.append("- [\(f.severity)] \(f.title): \(f.detail)") }
        lines.append("")
        lines.append("Devices:")
        for d in snapshot.devices {
            lines.append("- \(d.direction.label) \(d.name) [\(d.transport.label)] \(d.formatLabel) running=\(d.isRunning) uid=\(d.uid)")
        }
        lines.append("")
        lines.append("Apps using audio:")
        for c in snapshot.clients { lines.append("- \(c.name) play=\(c.isPlaying) rec=\(c.isRecording)") }
        if !snapshot.clientsAvailable { lines.append("- (app list unavailable)") }
        lines.append("")
        lines.append("Output list: \(settings.outputOrder.map(\.name).joined(separator: " > "))")
        lines.append("Input list: \(settings.inputOrder.map(\.name).joined(separator: " > "))")
        lines.append("Hidden: \(settings.hidden.map(\.label).joined(separator: ", "))")
        lines.append("")
        lines.append("Recent log:")
        for e in log.prefix(80) { lines.append("\(Self.stamp.string(from: e.at))  [\(e.kind.label)] \(e.text)") }
        return lines.joined(separator: "\n")
    }

    // MARK: Launch at login

    enum LoginState { case on, off, needsApproval }

    var loginState: LoginState {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    @Published private(set) var loginError: String?

    func setLaunchAtLogin(_ on: Bool) {
        guard !posed else { return }   // a rehearsal never changes how the Mac starts
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription). It only works for the copy in your Applications folder."
            note(.warning, "Launch at login: \(error.localizedDescription)")
        }
        objectWillChange.send()
    }
}
