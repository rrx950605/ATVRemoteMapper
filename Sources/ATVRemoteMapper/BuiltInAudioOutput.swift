import CoreAudio
import Foundation

struct LocalAudioDevice {
    let id: AudioDeviceID
    let builtIn: Bool
    let hasOutput: Bool
}

protocol LocalAudioAccess {
    func devices() throws -> [LocalAudioDevice]
    func defaultOutput() throws -> AudioDeviceID
    func setDefaultOutput(_ id: AudioDeviceID) throws
}

enum LocalAudioError: Error {
    case status(OSStatus), noUniqueBuiltInOutput, verificationFailed
}

enum BuiltInAudioOutput {
    static func select(from devices: [LocalAudioDevice], current: AudioDeviceID) throws -> AudioDeviceID {
        let candidates = devices.filter { $0.builtIn && $0.hasOutput }
        if candidates.contains(where: { $0.id == current }) { return current }
        guard candidates.count == 1, let device = candidates.first else {
            throw LocalAudioError.noUniqueBuiltInOutput
        }
        return device.id
    }

    static func switchOutput(using access: LocalAudioAccess = CoreAudioOutputAccess()) throws {
        let current = try access.defaultOutput()
        let target = try select(from: access.devices(), current: current)
        if target != current { try access.setDefaultOutput(target) }
        guard try access.defaultOutput() == target else { throw LocalAudioError.verificationFailed }
    }
}

struct CoreAudioOutputAccess: LocalAudioAccess {
    private func readUInt(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr else { throw LocalAudioError.status(status) }
        return value
    }

    func devices() throws -> [LocalAudioDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
        guard status == noErr else { throw LocalAudioError.status(status) }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty else { return [] }
        status = ids.withUnsafeMutableBytes { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, $0.baseAddress!) }
        guard status == noErr else { throw LocalAudioError.status(status) }
        return ids.compactMap { id in
            guard let transport = try? readUInt(id, kAudioDevicePropertyTransportType) else { return nil }
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr else { return nil }
            return LocalAudioDevice(id: id, builtIn: transport == kAudioDeviceTransportTypeBuiltIn, hasOutput: bytes > 0)
        }
    }

    func defaultOutput() throws -> AudioDeviceID {
        try readUInt(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }

    func setDefaultOutput(_ id: AudioDeviceID) throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = id
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value)
        guard status == noErr else { throw LocalAudioError.status(status) }
    }
}
