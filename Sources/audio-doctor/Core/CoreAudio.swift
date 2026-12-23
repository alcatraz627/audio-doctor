import AudioToolbox
import CoreAudio
import Foundation

/// Thin, typed wrappers over the CoreAudio property API.
///
/// Every CoreAudio question is "read property P of object O", answered by
/// filling a buffer. These helpers do that once, correctly, so the rest of the
/// app never touches raw pointers. Reads that fail return nil or a default
/// instead of throwing: a device can vanish between two reads, and that is
/// normal, not an error.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func has(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        return AudioObjectHasProperty(object, &a)
    }

    static func value<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, as _: T.Type) -> T? {
        var a = addr
        guard AudioObjectHasProperty(object, &a) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, raw) == noErr else { return nil }
        return raw.load(as: T.self)
    }

    static func array<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, of type: T.Type) -> [T] {
        list(object, addr, of: type) ?? []
    }

    /// A list, or nil when it could not be read, for the callers that must not take one for the other.
    static func list<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, of _: T.Type) -> [T]? {
        var a = addr
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return [] }
        let capacity = Int(size) / MemoryLayout<T>.stride
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, raw) == noErr else { return nil }
        // The second call can return fewer bytes than the first promised.
        let count = min(capacity, Int(size) / MemoryLayout<T>.stride)
        let typed = raw.bindMemory(to: T.self, capacity: capacity)
        return (0..<count).map { typed[$0] }
    }

    /// CoreAudio hands back CFStrings retained on our behalf; take ownership.
    static func string(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> String? {
        var a = addr
        guard AudioObjectHasProperty(object, &a) else { return nil }
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> OSStatus {
        var a = addr
        var v = value
        return withUnsafeBytes(of: &v) { buf in
            AudioObjectSetPropertyData(object, &a, 0, nil, UInt32(buf.count), buf.baseAddress!)
        }
    }

    static func settable(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        var ok: DarwinBoolean = false
        guard AudioObjectHasProperty(object, &a),
              AudioObjectIsPropertySettable(object, &a, &ok) == noErr else { return false }
        return ok.boolValue
    }

    /// Total channels a device exposes in one direction. Zero means the device
    /// does not play (or record) at all in that direction.
    static func channelCount(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

extension Direction {
    var scope: AudioObjectPropertyScope {
        self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }

    var defaultSelector: AudioObjectPropertySelector {
        self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
    }
}

extension Transport {
    init(code: UInt32) {
        switch code {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeBluetooth: self = .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE: self = .bluetoothLE
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeAggregate: self = .aggregate
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeThunderbolt: self = .thunderbolt
        default: self = .other
        }
    }
}
