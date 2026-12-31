// Reads the list of microphones and their properties from Core Audio. Opens nothing.
// Adapted from FluidVoice (GPLv3), AudioDeviceService.swift.
import CoreAudio
import IOKit

struct InputDevice: Equatable, Sendable {
    var id: AudioObjectID
    var uid: String
    var name: String
    var hasInput = true
    var transport: UInt32 = kAudioDeviceTransportTypeBuiltIn
    /// Set when a headset sits in the Mac's own audio jack.
    var isJack = false

    var isBluetooth: Bool { [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(self.transport) }
    var isMacMicrophone: Bool { self.transport == kAudioDeviceTransportTypeBuiltIn && !self.isJack }
    var isAggregate: Bool { [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate].contains(self.transport) }
    /// Loopback devices are silent and an iPhone would wake up: never pick those for the user.
    var isGoodFallback: Bool {
        ![kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeUnknown, kAudioDeviceTransportTypeContinuityCaptureWired,
          kAudioDeviceTransportTypeContinuityCaptureWireless].contains(self.transport) && !self.isAggregate
    }
}

enum CoreAudio {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// One plain value, or nil when the object does not have it.
    static func read<Value: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: Value) -> Value? {
        var (address, value, size) = (address, initial, UInt32(MemoryLayout<Value>.size))
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var (address, size) = (self.address(selector), UInt32(MemoryLayout<CFString?>.size))
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func objects(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var (address, size) = (address, UInt32(0))
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func inputStreams(of device: AudioObjectID) -> [AudioStreamID] {
        self.objects(device, self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput))
    }

    /// What the device delivers right now. A Bluetooth headset changes this when its microphone opens.
    static func format(of device: AudioObjectID) -> AudioStreamBasicDescription? {
        self.inputStreams(of: device).first.flatMap {
            self.read($0, self.address(kAudioStreamPropertyVirtualFormat), AudioStreamBasicDescription())
        }
    }

    static func isAlive(_ device: AudioObjectID) -> Bool {
        self.read(device, self.address(kAudioDevicePropertyDeviceIsAlive), UInt32(0)) == 1
    }

    static func defaultInput() -> AudioObjectID? {
        self.read(self.system, self.address(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func devices() -> [InputDevice] {
        self.objects(self.system, self.address(kAudioHardwarePropertyDevices)).compactMap { id in
            guard let uid = self.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let source = self.read(id, self.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeInput), UInt32(0))
            return InputDevice(
                id: id, uid: uid,
                name: self.string(id, kAudioObjectPropertyName) ?? uid,
                hasInput: !self.inputStreams(of: id).isEmpty,
                transport: self.read(id, self.address(kAudioDevicePropertyTransportType), UInt32(0)) ?? kAudioDeviceTransportTypeUnknown,
                isJack: source == 0x656d_6963 // "emic", an external microphone
            )
        }
    }

    /// With the lid closed the Mac's own microphone is still listed and "alive", but it records silence.
    static func isLidClosed() -> Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(power) }
        let state = IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return state?.takeRetainedValue() as? Bool ?? false
    }
}
