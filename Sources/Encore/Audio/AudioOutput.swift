import CoreAudio
import Engine
import Foundation

/// The system's default output, and the virtual device the engine streams from
enum AudioOutput {
    private static let previousKey = "previousOutputUID"
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func device(uid: String) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var name = uid as CFString
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    static var virtualDevice: AudioObjectID? { device(uid: VirtualDeviceUID) }

    static var current: AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &device) == noErr && device != kAudioObjectUnknown ? device : nil
    }

    static func uid(of device: AudioObjectID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    @discardableResult
    static func use(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var value = device
        return AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value) == noErr
    }

    /// Sends the Mac's sound to the engine and remembers where it went before
    static func switchToEngine() {
        guard let virtual = virtualDevice, let now = current, now != virtual else { return }
        if let previous = uid(of: now) { UserDefaults.standard.set(previous, forKey: previousKey) }
        use(virtual)
    }

    static func leaveEngine() {
        guard let virtual = virtualDevice, current == virtual else { return }
        let previous = UserDefaults.standard.string(forKey: previousKey).flatMap(device(uid:))
        if let target = previous ?? builtIn { use(target) }
    }

    /// The headphones' own output, which macOS publishes while it holds them
    static func headphones(address: String) -> AudioObjectID? {
        device(uid: address.replacingOccurrences(of: ":", with: "-").uppercased() + ":output")
    }

    private static var builtIn: AudioObjectID? {
        var list = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return nil }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { device in
            var transport = address(kAudioDevicePropertyTransportType)
            var kind: UInt32 = 0
            var kindSize = UInt32(MemoryLayout<UInt32>.size)
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var streamSize: UInt32 = 0
            return AudioObjectGetPropertyData(device, &transport, 0, nil, &kindSize, &kind) == noErr && kind == kAudioDeviceTransportTypeBuiltIn
                && AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamSize) == noErr && streamSize > 0
        }
    }
}
