import CoreAudio

/// Makes macOS ask for the sound of other apps. There is no call for it: the question comes when an app records that
/// sound, so this records it for a moment and throws it away.
public enum SystemAudioAccess {
    @concurrent @Sendable public static func request() async {
        let system = AudioHardwareSystem.shared
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard let tap = try? system.makeProcessTap(description: description) else { return }
        defer { try? system.destroyProcessTap(tap) }
        let recorder = try? system.makeAggregateDevice(description: [
            kAudioAggregateDeviceNameKey: "Gallium",
            kAudioAggregateDeviceUIDKey: "app.getgallium.access",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ])
        guard let recorder else { return }
        defer { try? system.destroyAggregateDevice(recorder) }
        var procedure: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&procedure, recorder.id, nil, { _, _, _, _, _ in }) == noErr else {
            return
        }
        defer { if let procedure { AudioDeviceDestroyIOProcID(recorder.id, procedure) } }
        guard AudioDeviceStart(recorder.id, procedure) == noErr else { return }
        try? await Task.sleep(for: .seconds(1))
        AudioDeviceStop(recorder.id, procedure)
    }
}
