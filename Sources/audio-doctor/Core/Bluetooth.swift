import CoreBluetooth
import Foundation
@preconcurrency import IOBluetooth

/// Talks to paired Bluetooth devices: list them, and drop and re-open a
/// connection.
///
/// Reconnecting is the reliable way out of a stuck call mode: macOS sometimes
/// leaves a headset in its hands-free profile after the last app lets go of
/// the mic, and only a fresh connection brings it back to stereo.
@MainActor
enum Bluetooth {
    enum ReconnectResult { case reconnected, failed, cancelled, notIdentified }

    /// False when the person has refused Audio Doctor Bluetooth access.
    static var accessDenied: Bool {
        let a = CBManager.authorization
        return a == .denied || a == .restricted
    }

    private static var cachedNames: [String] = []
    private static var cachedAt = Date.distantPast

    /// False in a run that only draws pictures, so it never puts a permission question on the screen.
    static var mayAsk = true

    /// Paired device names, kept for a minute. Read away from the main thread: the first
    /// read waits for as long as macOS's Bluetooth question goes unanswered.
    static func pairedNames() async -> [String] {
        guard mayAsk else { return [] }
        if Date().timeIntervalSince(cachedAt) > 60 {
            let names = await Task.detached {
                ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).compactMap { $0.name }.sorted()
            }.value
            (cachedNames, cachedAt) = (names, Date())
        }
        return cachedNames
    }

    /// The paired device behind an audio endpoint, or nil when it can't be
    /// identified for certain. Disconnecting the wrong headset is worse than
    /// doing nothing, so a known address must match exactly, and a name is
    /// trusted only when exactly one paired device carries it.
    static func paired(name: String, address: String?) -> IOBluetoothDevice? {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        if let addr = address.map(normalise) {
            return devices.first { $0.addressString.map(normalise) == addr }
        }
        let named = devices.filter { $0.name == name }
        return named.count == 1 ? named[0] : nil
    }

    /// Drop the connection and open it again.
    ///
    /// `stillSafe` is asked at the last moment before disconnecting, so a call
    /// that started since the decision is never cut. Opening uses the
    /// asynchronous IOBluetooth call on the main run loop, retried up to three
    /// times, so nothing blocks and a busy headset gets a second chance.
    static func reconnect(name: String, address: String?, disconnectFirst: Bool,
                          stillSafe: @escaping @MainActor () -> Bool,
                          onAttempt: @escaping @MainActor (Int) -> Void = { _ in },
                          completion: @escaping @MainActor (ReconnectResult) -> Void) {
        guard let bt = paired(name: name, address: address) else {
            completion(.notIdentified)
            return
        }
        guard stillSafe() else {
            completion(.cancelled)
            return
        }
        if disconnectFirst, bt.isConnected() { bt.closeConnection() }
        attempt(bt, remaining: attempts, delay: disconnectFirst ? 2 : 0, onAttempt: onAttempt, completion: completion)
    }

    /// How many times a reconnect tries before giving up.
    static let attempts = 3

    private static func attempt(_ bt: IOBluetoothDevice, remaining: Int, delay: TimeInterval,
                                onAttempt: @escaping @MainActor (Int) -> Void,
                                completion: @escaping @MainActor (ReconnectResult) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                onAttempt(attempts - remaining + 1)
                let waiter = ConnectWaiter { ok in
                    if ok { completion(.reconnected) }
                    else if remaining > 1 {
                        attempt(bt, remaining: remaining - 1, delay: 2, onAttempt: onAttempt, completion: completion)
                    }
                    else { completion(.failed) }
                }
                waiter.start(bt)
            }
        }
    }

    private static func normalise(_ s: String) -> String {
        s.lowercased().filter(\.isHexDigit)
    }
}

/// Receives IOBluetooth's "connection finished" callback, with a timeout in
/// case it never comes. Keeps itself alive until one of the two fires.
@MainActor
private final class ConnectWaiter: NSObject {
    private let done: @MainActor (Bool) -> Void
    private var finished = false
    private var selfRef: ConnectWaiter?

    init(done: @escaping @MainActor (Bool) -> Void) {
        self.done = done
    }

    func start(_ bt: IOBluetoothDevice) {
        selfRef = self
        if bt.openConnection(self) != kIOReturnSuccess { finish(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            MainActor.assumeIsolated { self?.finish(bt.isConnected()) }
        }
    }

    @objc nonisolated func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        let ok = status == kIOReturnSuccess
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.finish(ok) }
        }
    }

    private func finish(_ ok: Bool) {
        guard !finished else { return }
        finished = true
        done(ok)
        selfRef = nil
    }
}
