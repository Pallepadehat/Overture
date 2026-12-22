import CoreAudio
import Observation

/// The places sound can come out of, and the one in use. Builds on WatchMyMusic's monitor.
@MainActor @Observable
final class AudioOutputs {
    struct Device: Equatable, Identifiable {
        let id: AudioDeviceID
        let name: String
        let symbol: String
    }

    private(set) var devices: [Device] = []
    private(set) var currentID: AudioDeviceID = 0
    var current: Device? { devices.first { $0.id == currentID } }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    init() {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(Self.system, &address, .main) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        refresh()
    }

    func select(_ device: Device) {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice), id = device.id
        AudioObjectSetPropertyData(Self.system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    }

    private func refresh() {
        currentID = Self.value(Self.system, kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0)) ?? 0
        var address = Self.address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(Self.system, &address, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(Self.system, &address, 0, nil, &size, &ids) == noErr else { return }
        let found = ids.filter(Self.isOutput).compactMap { id -> Device? in
            guard let name: CFString = Self.value(id, kAudioObjectPropertyName, "" as CFString) else { return nil }
            return Device(id: id, name: name as String, symbol: Self.symbol(name as String, Self.value(id, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0))
        }
        if found != devices { devices = found }
    }

    private static func isOutput(_ id: AudioDeviceID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        // Our own equalizer device is private, but macOS still lists it to us.
        let name: CFString? = value(id, kAudioObjectPropertyName, "" as CFString)
        return !((name as String?) ?? "").hasPrefix("Overture")
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0) } == noErr ? value : nil
    }

    /// The symbol Apple uses for this kind of device.
    private static func symbol(_ name: String, _ transport: UInt32) -> String {
        let name = name.lowercased()
        if name.contains("airpods max") { return "airpods.max" }
        if name.contains("airpods pro") { return "airpods.pro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }
        if name.contains("homepod") { return "homepod.fill" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeBuiltIn: return name.contains("headphone") ? "headphones" : "laptopcomputer"
        default: return "hifispeaker"
        }
    }
}
