import ClaudeMacKit
import Combine
import Foundation

/// Keeps the desktop widget's file up to date and does what its buttons ask.
/// The installed app does this and no other copy, so a test never speaks for it.
@MainActor
final class DesktopWidget {
    private let model: DoctorModel
    private let host = WidgetHost(folder: "Audio Doctor")
    private var feed: AnyCancellable?
    private var published: SoundState?

    init?(model: DoctorModel) {
        guard Bundle.main.bundleIdentifier == "dev.audio-doctor.menubar", Bundle.main.bundlePath.hasSuffix(".app"), !model.observeOnly else { return nil }
        self.model = model
        host.start()
        host.on("NextOutput") { [weak self] in self?.next(.output) }
        host.on("NextMic") { [weak self] in self?.next(.input) }
        host.on("HealingOff") { [weak self] in self?.model.settings.enabled = false }
        host.on("HealingOn") { [weak self] in self?.model.settings.enabled = true }
        feed = model.objectWillChange.debounce(for: .seconds(0.3), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.publish() }
        publish()
    }

    private func publish() {
        guard model.hasRead else { return }
        let state = Self.state(of: model)
        host.publish(state, headline: state.headline)
        published = state
    }

    static func state(of model: DoctorModel) -> SoundState {
        func side(_ d: Direction) -> SoundState.Side? {
            model.snapshot.current(d).map {
                .init(name: $0.name, symbol: $0.symbol, why: model.explanations[d] ?? "", next: after($0, model.menuDevices(d))?.name)
            }
        }
        let worst = Diagnosis.worst(model.findings), top = model.findings.first { $0.severity == worst }
        return SoundState(word: worst >= .warn ? top?.title ?? "Needs a look" : model.settings.enabled ? "Sound is well" : "Healing is off", level: worst == .bad ? 2 : worst == .warn ? 1 : 0,
                          healing: model.settings.enabled, output: side(.output), input: side(.input),
                          volume: model.outputVolumeSettable && !model.outputMuted ? model.outputVolume.map { (Double($0) * 20).rounded() / 20 } : nil)
    }

    /// The next device in the order the panel lists them, round to the first.
    /// Virtual ones are passed over: nobody means to send sound to a loopback
    /// from the desktop.
    static func after(_ now: DeviceInfo, _ all: [DeviceInfo]) -> DeviceInfo? {
        let real = all.filter { $0.canBeDefault && (!$0.isVirtual || $0.id == now.id) }
        guard real.count > 1, let i = real.firstIndex(where: { $0.id == now.id }) else { return nil }
        return real[(i + 1) % real.count]
    }

    /// Moves on only to the device the widget was last told to name. The devices
    /// may have changed since, and sound must not go anywhere the button did not say.
    private func next(_ d: Direction) {
        let side: KeyPath<SoundState, SoundState.Side?> = d == .output ? \.output : \.input
        guard Self.state(of: model).offers(as: published, side),
              let now = model.snapshot.current(d), let to = Self.after(now, model.menuDevices(d)) else { return }
        model.choose(to)
    }
}
