import CoreAudio
import Synchronization

enum CaptureError: Error {
    case noMicrophone
    case failed
}

/// An open microphone, if asked for together with a tap on everything the Mac plays. Both are then parts of one
/// private combined device, so they share a clock and can not drift apart. Audio stays in memory.
final class CoreAudioCapture: AudioCapture {
    private struct Parts {
        var device: AudioObjectID
        var procedure: AudioDeviceIOProcID?
        var combined: AudioHardwareAggregateDevice?
        var tap: AudioHardwareTap?
    }

    let audio: AsyncStream<CapturedAudio>
    private let continuation: AsyncStream<CapturedAudio>.Continuation
    private let parts: Mutex<Parts?>

    init(microphone: AudioHardwareDevice, withReference: Bool) throws {
        // Half a minute at most, should the models ever fall behind.
        (audio, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(3_000))
        var parts = Parts(device: microphone.id)
        do {
            if withReference { try Self.addTap(to: microphone, &parts) }
            let rate = try AudioHardwareDevice(id: parts.device).nominalSampleRate
            try Self.start(&parts, rate: rate, hasReference: withReference, continuation)
        } catch {
            Self.release(parts)
            throw error
        }
        self.parts = Mutex(parts)
    }

    deinit { close() }

    func close() {
        let parts = parts.withLock { parts in
            defer { parts = nil }
            return parts
        }
        if let parts { Self.release(parts) }
        continuation.finish()
    }

    private static func addTap(to microphone: AudioHardwareDevice, _ parts: inout Parts) throws {
        let system = AudioHardwareSystem.shared
        // Gallium's own voice is part of it.
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard let tap = try system.makeProcessTap(description: description) else { throw CaptureError.failed }
        parts.tap = tap
        let id = try microphone.uid
        // Without the auto start key: with it the microphone would wait for the first sound of the Mac.
        parts.combined = try system.makeAggregateDevice(description: [
            kAudioAggregateDeviceNameKey: "Gallium",
            kAudioAggregateDeviceUIDKey: "app.getgallium.hearing." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: id,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: id]],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ])
        guard let combined = parts.combined else { throw CaptureError.failed }
        parts.device = combined.id
    }

    private static func start(
        _ parts: inout Parts, rate: Double, hasReference: Bool, _ continuation: AsyncStream<CapturedAudio>.Continuation
    ) throws {
        let queue = DispatchQueue(label: "app.getgallium.hearing.capture", qos: .userInteractive)
        let created = AudioDeviceCreateIOProcIDWithBlock(&parts.procedure, parts.device, queue) {
            now, input, time, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first else { return }
            let microphone = mono(first)
            guard !microphone.isEmpty else { return }
            var reference: [Float]?
            // The tap comes after the streams of the microphone.
            if hasReference, buffers.count > 1, let last = buffers.last {
                let played = mono(last)
                if played.count == microphone.count { reference = played }
            }
            let age = AudioConvertHostTimeToNanos(
                now.pointee.mHostTime &- min(time.pointee.mHostTime, now.pointee.mHostTime))
            continuation.yield(
                CapturedAudio(
                    microphone: microphone, reference: reference, sampleRate: rate,
                    time: .now - .nanoseconds(Int64(min(age, 1_000_000_000)))))
        }
        guard created == noErr, AudioDeviceStart(parts.device, parts.procedure) == noErr else {
            throw CaptureError.failed
        }
    }

    private static func release(_ parts: Parts) {
        if let procedure = parts.procedure {
            AudioDeviceStop(parts.device, procedure)
            AudioDeviceDestroyIOProcID(parts.device, procedure)
        }
        if let combined = parts.combined { try? AudioHardwareSystem.shared.destroyAggregateDevice(combined) }
        if let tap = parts.tap { try? AudioHardwareSystem.shared.destroyProcessTap(tap) }
    }

    /// The mean of the first two channels: on an audio interface the others are not the microphone.
    private static func mono(_ buffer: AudioBuffer) -> [Float] {
        let channels = Int(buffer.mNumberChannels)
        guard channels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return [] }
        let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
        if channels == 1 { return Array(UnsafeBufferPointer(start: data, count: frames)) }
        return (0..<frames).map { (data[$0 * channels] + data[$0 * channels + 1]) / 2 }
    }
}
