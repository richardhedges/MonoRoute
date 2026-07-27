import AppKit
import AudioToolbox
import Foundation

enum CoreAudioError: LocalizedError {
    case status(OSStatus, String)

    var errorDescription: String? {
        switch self {
        case let .status(status, operation):
            return "\(operation) failed with Core Audio status \(status)"
        }
    }
}

enum CoreAudioService {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)
    static let virtualMicName = "MonoRoute Mic"
    static let virtualMicUID = "MonoRoute Mic_UID"

    static func readUInt32(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(
            object, &address, 0, nil, &size, &value)
        guard status == noErr else {
            throw CoreAudioError.status(status, "Read property \(selector)")
        }
        return value
    }

    static func readDouble(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(
            object, &address, 0, nil, &size, &value)
        guard status == noErr else {
            throw CoreAudioError.status(status, "Read property \(selector)")
        }
        return value
    }

    static func readString(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(
                object, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else {
            throw CoreAudioError.status(status, "Read string property \(selector)")
        }
        return value.takeRetainedValue() as String
    }

    static func readObjectArray(
        object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            object, &address, 0, nil, &size)
        guard status == noErr else {
            throw CoreAudioError.status(status, "Size array property \(selector)")
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var values = [AudioObjectID](
            repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        status = values.withUnsafeMutableBufferPointer { buffer in
            AudioObjectGetPropertyData(
                object, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else {
            throw CoreAudioError.status(status, "Read array property \(selector)")
        }
        return values
    }

    static func deviceIDs() throws -> [AudioDeviceID] {
        try readObjectArray(
            object: systemObject,
            selector: kAudioHardwarePropertyDevices)
    }

    static func processObjectIDs() throws -> [AudioObjectID] {
        try readObjectArray(
            object: systemObject,
            selector: kAudioHardwarePropertyProcessObjectList)
    }

    static func channelCount(
        device: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            device, &address, 0, nil, &size) == noErr,
            size >= UInt32(MemoryLayout<AudioBufferList>.size)
        else {
            return 0
        }

        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(
            device, &address, 0, nil, &size, raw) == noErr
        else {
            return 0
        }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        return UnsafeMutableAudioBufferListPointer(list)
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func preferredChannels(
        device: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> (left: Int, right: Int) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var channels: [UInt32] = [1, 2]
        var size = UInt32(MemoryLayout<UInt32>.size * 2)
        let status = channels.withUnsafeMutableBufferPointer { buffer in
            AudioObjectGetPropertyData(
                device, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else { return (1, 2) }
        return (max(1, Int(channels[0])), max(1, Int(channels[1])))
    }

    static func deviceInfo(_ id: AudioDeviceID) -> AudioDeviceInfo? {
        guard
            let name = try? readString(
                object: id, selector: kAudioObjectPropertyName),
            let uid = try? readString(
                object: id, selector: kAudioDevicePropertyDeviceUID)
        else {
            return nil
        }
        return AudioDeviceInfo(
            id: id,
            uid: uid,
            name: name,
            inputChannels: channelCount(
                device: id, scope: kAudioDevicePropertyScopeInput),
            outputChannels: channelCount(
                device: id, scope: kAudioDevicePropertyScopeOutput),
            sampleRate: (try? readDouble(
                object: id,
                selector: kAudioDevicePropertyNominalSampleRate)) ?? 0,
            preferredInputChannels: preferredChannels(
                device: id, scope: kAudioDevicePropertyScopeInput),
            preferredOutputChannels: preferredChannels(
                device: id, scope: kAudioDevicePropertyScopeOutput)
        )
    }

    static func devices() -> [AudioDeviceInfo] {
        ((try? deviceIDs()) ?? [])
            .compactMap(deviceInfo)
            .filter { !$0.name.hasPrefix("MonoRoute-") }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    static func inputDevices() -> [AudioDeviceInfo] {
        devices().filter {
            $0.inputChannels > 0 && $0.uid != virtualMicUID
        }
    }

    static func outputDevices() -> [AudioDeviceInfo] {
        devices().filter { $0.outputChannels > 0 }
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            systemObject, &address, 0, nil, &size, &id) == noErr,
            id != kAudioObjectUnknown
        else {
            return nil
        }
        return id
    }

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            systemObject, &address, 0, nil, &size, &id) == noErr,
            id != kAudioObjectUnknown
        else {
            return nil
        }
        return id
    }

    static func isAggregate(_ device: AudioDeviceID) -> Bool {
        (try? readUInt32(
            object: device, selector: kAudioObjectPropertyClass)) ==
            kAudioAggregateDeviceClassID
    }

    static func aggregateSubDeviceUIDs(_ device: AudioDeviceID) -> [String]? {
        guard isAggregate(device) else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioAggregateDevicePropertyFullSubDeviceList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            device, &address, 0, nil, &size) == noErr
        else {
            return nil
        }
        var value: Unmanaged<CFArray>?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(
                device, &address, 0, nil, &size, pointer)
        }
        guard status == noErr,
              let values = value?.takeRetainedValue() as? [String],
              !values.isEmpty
        else {
            return nil
        }
        return values
    }

    static func streamCount(
        device: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            device, &address, 0, nil, &size) == noErr
        else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }

    static func transportType(_ device: AudioDeviceID) -> UInt32 {
        (try? readUInt32(
            object: device,
            selector: kAudioDevicePropertyTransportType)) ?? 0
    }
}
