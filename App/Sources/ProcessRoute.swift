import AudioToolbox
import Foundation

/// Routes one application's public Core Audio process tap to one output device.
///
/// The implementation is intentionally limited to explicit app mappings. It never
/// writes kAudioHardwarePropertyDefaultOutputDevice or
/// kAudioHardwarePropertyDefaultInputDevice.
///
/// The process-tap/aggregate pattern is derived from FineTune's GPL-3 implementation:
/// https://github.com/ronitsingh10/FineTune
final class ProcessRoute: @unchecked Sendable {
    let appIdentifier: String
    let processObjectIDs: [AudioObjectID]
    let targetDeviceUID: String

    private let targetDevice: AudioDeviceInfo
    private let queue: DispatchQueue
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tapDescription: CATapDescription?
    private let preferredLeft: Int
    private let preferredRight: Int

    init(app: AudioAppInfo, targetDevice: AudioDeviceInfo) {
        appIdentifier = app.persistenceIdentifier
        processObjectIDs = app.processObjectIDs
        targetDeviceUID = targetDevice.uid
        self.targetDevice = targetDevice
        queue = DispatchQueue(
            label: "MonoRoute.ProcessRoute.\(app.persistenceIdentifier)",
            qos: .userInitiated)
        preferredLeft = max(0, targetDevice.preferredOutputChannels.left - 1)
        preferredRight = max(0, targetDevice.preferredOutputChannels.right - 1)
    }

    func start() throws {
        guard tapID == kAudioObjectUnknown else { return }

        let description = CATapDescription(
            stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &newTapID)
        guard status == noErr else {
            throw CoreAudioError.status(status, "Create process tap")
        }
        tapID = newTapID
        tapDescription = description

        do {
            let aggregateDescription = buildAggregateDescription(
                tapUUID: description.uuid)
            var newAggregateID = AudioObjectID(kAudioObjectUnknown)
            status = AudioHardwareCreateAggregateDevice(
                aggregateDescription as CFDictionary, &newAggregateID)
            guard status == noErr else {
                throw CoreAudioError.status(
                    status, "Create private routing aggregate")
            }
            aggregateID = newAggregateID

            guard waitUntilAggregateReady() else {
                throw CoreAudioError.status(
                    kAudioHardwareUnspecifiedError,
                    "Wait for private routing aggregate")
            }

            status = AudioDeviceCreateIOProcIDWithBlock(
                &ioProcID, aggregateID, queue
            ) { [weak self] _, inputData, _, outputData, _ in
                guard let self else {
                    Self.clear(outputData)
                    return
                }
                self.copyTapInput(inputData, to: outputData)
            }
            guard status == noErr else {
                throw CoreAudioError.status(status, "Create routing IO proc")
            }

            try disableHardwareInputStreams()

            status = AudioDeviceStart(aggregateID, ioProcID)
            guard status == noErr else {
                throw CoreAudioError.status(status, "Start app output route")
            }
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown, let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        tapDescription = nil
    }

    deinit {
        stop()
    }

    private func buildAggregateDescription(tapUUID: UUID) -> [String: Any] {
        let expanded = CoreAudioService.aggregateSubDeviceUIDs(targetDevice.id)
        let subDeviceUIDs = expanded ?? [targetDevice.uid]
        let didFlatten = expanded != nil
        let firstSubDevice = CoreAudioService.devices()
            .first(where: { $0.uid == subDeviceUIDs.first })
        let singleFlattenHasOneStream =
            didFlatten &&
            subDeviceUIDs.count == 1 &&
            firstSubDevice.map {
                CoreAudioService.streamCount(
                    device: $0.id,
                    scope: kAudioObjectPropertyScopeOutput) == 1
            } == true
        let isStacked = !singleFlattenHasOneStream

        let subDevices = subDeviceUIDs.enumerated().map { index, uid in
            [
                kAudioSubDeviceUIDKey: uid,
                kAudioSubDeviceDriftCompensationKey: index > 0
            ] as [String: Any]
        }

        let transport = CoreAudioService.transportType(targetDevice.id)
        let tapDriftCompensation =
            transport != kAudioDeviceTransportTypeVirtual &&
            transport != kAudioDeviceTransportTypeBluetooth &&
            transport != kAudioDeviceTransportTypeBluetoothLE

        return [
            kAudioAggregateDeviceNameKey:
                "MonoRoute-\(appIdentifier)",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey:
                subDeviceUIDs[0],
            kAudioAggregateDeviceClockDeviceKey:
                subDeviceUIDs[0],
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: isStacked,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: subDevices,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey:
                        tapDriftCompensation,
                    kAudioSubTapUIDKey: tapUUID.uuidString
                ]
            ]
        ]
    }

    private func waitUntilAggregateReady() -> Bool {
        for _ in 0..<200 {
            if CoreAudioService.channelCount(
                device: aggregateID,
                scope: kAudioDevicePropertyScopeOutput) > 0 {
                return true
            }
            usleep(10_000)
        }
        return false
    }

    /// Marks the wrapped output device's input streams unused by this IO proc.
    ///
    /// A process-tap aggregate built around a duplex interface exposes both the
    /// interface's hardware inputs and the trailing tap stream(s). Leaving every
    /// input marked active can power the interface's microphone path even though
    /// this route only consumes the tap. Keep the trailing tap streams and turn
    /// off all leading hardware-input streams before starting the device.
    private func disableHardwareInputStreams() throws {
        guard let ioProcID else {
            throw CoreAudioError.status(
                kAudioHardwareUnspecifiedError,
                "Configure routing input stream usage")
        }

        let inputCount = CoreAudioService.streamCount(
            device: aggregateID,
            scope: kAudioObjectPropertyScopeInput)
        let outputCount = CoreAudioService.streamCount(
            device: aggregateID,
            scope: kAudioObjectPropertyScopeOutput)
        guard inputCount > 0, outputCount > 0 else {
            throw CoreAudioError.status(
                kAudioHardwareUnspecifiedError,
                "Read routing stream layout")
        }

        let tapStreamCount = min(outputCount, inputCount)
        guard inputCount > tapStreamCount else {
            return
        }

        let headerSize =
            MemoryLayout<UnsafeMutableRawPointer>.size +
            MemoryLayout<UInt32>.size
        let totalSize =
            headerSize + inputCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: totalSize,
            alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { raw.deallocate() }

        raw.storeBytes(
            of: unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self),
            as: UnsafeMutableRawPointer.self)
        raw.storeBytes(
            of: UInt32(inputCount),
            toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size,
            as: UInt32.self)

        let flags = raw.advanced(by: headerSize)
        for index in 0..<inputCount {
            let isTapStream: UInt32 =
                index >= inputCount - tapStreamCount ? 1 : 0
            flags.advanced(
                by: index * MemoryLayout<UInt32>.size
            ).storeBytes(of: isTapStream, as: UInt32.self)
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectSetPropertyData(
            aggregateID,
            &address,
            0,
            nil,
            UInt32(totalSize),
            raw)
        guard status == noErr else {
            throw CoreAudioError.status(
                status,
                "Disable wrapped hardware input streams")
        }
    }

    private static func clear(
        _ outputData: UnsafeMutablePointer<AudioBufferList>
    ) {
        for buffer in UnsafeMutableAudioBufferListPointer(outputData) {
            if let data = buffer.mData {
                memset(data, 0, Int(buffer.mDataByteSize))
            }
        }
    }

    /// Copies the trailing process-tap buffers to the aggregate's output buffers.
    /// Hardware input streams, when present on a duplex target, precede the tap.
    private func copyTapInput(
        _ inputData: UnsafePointer<AudioBufferList>,
        to outputData: UnsafeMutablePointer<AudioBufferList>
    ) {
        let inputs = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: inputData))
        let outputs = UnsafeMutableAudioBufferListPointer(outputData)
        let inputCount = inputs.count
        let outputCount = outputs.count

        for outputIndex in 0..<outputCount {
            let output = outputs[outputIndex]
            guard let outputRaw = output.mData else { continue }
            memset(outputRaw, 0, Int(output.mDataByteSize))

            let inputIndex = inputCount > outputCount
                ? inputCount - outputCount + outputIndex
                : outputIndex
            guard inputIndex < inputCount,
                  let inputRaw = inputs[inputIndex].mData
            else {
                continue
            }

            let input = inputs[inputIndex]
            let inputChannels = max(1, Int(input.mNumberChannels))
            let outputChannels = max(1, Int(output.mNumberChannels))
            let inputSampleCount =
                Int(input.mDataByteSize) / MemoryLayout<Float>.size
            let outputSampleCount =
                Int(output.mDataByteSize) / MemoryLayout<Float>.size
            let frameCount = min(
                inputSampleCount / inputChannels,
                outputSampleCount / outputChannels)
            guard frameCount > 0 else { continue }

            let source = inputRaw.assumingMemoryBound(to: Float.self)
            let destination = outputRaw.assumingMemoryBound(to: Float.self)
            let safeLeft = min(preferredLeft, outputChannels - 1)
            let safeRight = min(preferredRight, outputChannels - 1)

            if inputChannels == outputChannels {
                memcpy(
                    destination,
                    source,
                    frameCount * inputChannels * MemoryLayout<Float>.size)
            } else if inputChannels == 2 && outputChannels > 2 {
                for frame in 0..<frameCount {
                    let inputBase = frame * 2
                    let outputBase = frame * outputChannels
                    destination[outputBase + safeLeft] = source[inputBase]
                    destination[outputBase + safeRight] = source[inputBase + 1]
                }
            } else if inputChannels == 1 && outputChannels > 1 {
                for frame in 0..<frameCount {
                    let outputBase = frame * outputChannels
                    destination[outputBase + safeLeft] = source[frame]
                    destination[outputBase + safeRight] = source[frame]
                }
            } else {
                let channels = min(inputChannels, outputChannels)
                for frame in 0..<frameCount {
                    let inputBase = frame * inputChannels
                    let outputBase = frame * outputChannels
                    for channel in 0..<channels {
                        destination[outputBase + channel] =
                            source[inputBase + channel]
                    }
                }
            }
        }
    }
}
