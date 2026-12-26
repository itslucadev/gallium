import AVFoundation
import AppKit
import CoreAudio
import Hearing
import Synchronization

/// The real audio devices of the Mac. Listing devices and apps needs no permission; only `open` does.
struct CoreAudioSystem: AudioSystem {
    func mayUseMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func open(withReference: Bool) throws -> any AudioCapture {
        guard let microphone = try AudioHardwareSystem.shared.defaultInputDevice else {
            throw CaptureError.noMicrophone
        }
        return try CoreAudioCapture(microphone: microphone, withReference: withReference)
    }

    func situations() -> AsyncStream<AudioSituation> {
        let (stream, continuation) = AsyncStream<AudioSituation>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let watch = SituationWatch { continuation.yield($0) }
        continuation.onTermination = { _ in watch.end() }
        watch.begin()
        return stream
    }

    static func situation(isAsleep: Bool) -> AudioSituation {
        let system = AudioHardwareSystem.shared
        let own = getpid()
        var situation = AudioSituation(time: .now, isAsleep: isAsleep)
        if let input = try? system.defaultInputDevice, let id = try? input.uid {
            situation.microphone = Microphone(id: id, name: (try? input.name) ?? id)
        }
        if let output = try? system.defaultOutputDevice {
            situation.output = AudioOutput(isHeadphones: isHeadphones(output), isRunning: isRunningSomewhere(output))
        }
        situation.processes = ((try? system.processes) ?? []).compactMap { process in
            guard (try? process.isRunning) == true, let pid = try? process.pid, pid != own else { return nil }
            return AudioProcess(
                bundleID: (try? process.bundleID) ?? "", usesMicrophone: (try? process.isRunningInput) ?? false,
                playsSound: (try? process.isRunningOutput) ?? false,
                pid: pid)
        }
        return situation
    }

    /// Everything that uses a microphone right now, Gallium too.
    static func recorders() -> Set<AudioObjectID> {
        Set(
            ((try? AudioHardwareSystem.shared.processes) ?? []).map(\.id).filter {
                value(of: kAudioProcessPropertyIsRunningInput, in: $0) == 1
            })
    }

    /// Everything that plays sound right now.
    static func players() -> Set<AudioObjectID> {
        Set(
            ((try? AudioHardwareSystem.shared.processes) ?? []).map(\.id).filter {
                value(of: kAudioProcessPropertyIsRunningOutput, in: $0) == 1
            })
    }

    /// When in doubt these are speakers: cancelling an echo that is not there costs only processor time.
    private static func isHeadphones(_ device: AudioHardwareDevice) -> Bool {
        let streams = (try? device.streams) ?? []
        let outputs = streams.filter { (try? $0.direction) == .output }
        if outputs.contains(where: { (try? $0.terminalType) == kAudioStreamTerminalTypeHeadphones }) { return true }
        if value(of: kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput, in: device.id)
            == headphones
        {
            return true
        }
        // A headset: Bluetooth, and with a microphone of its own.
        let transport = try? device.transportType
        let isBluetooth = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
        return isBluetooth && !outputs.contains { (try? $0.terminalType) == kAudioStreamTerminalTypeSpeaker }
    }

    /// 'hdpn', the data source of the headphone socket.
    private static let headphones: UInt32 = 0x6864_706E

    private static func isRunningSomewhere(_ device: AudioHardwareDevice) -> Bool {
        value(of: kAudioDevicePropertyDeviceIsRunningSomewhere, in: device.id) == 1
    }

    private static func value(
        of selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        in object: AudioObjectID
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}

/// Follows devices, apps and sleep, on its own queue.
private final class SituationWatch: @unchecked Sendable {
    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "app.getgallium.hearing.situation")
    private let report: @Sendable (AudioSituation) -> Void
    private var timer: (any DispatchSourceTimer)?
    private var recorderTimer: (any DispatchSourceTimer)?
    private var recorders: Set<AudioObjectID> = []
    private var players: Set<AudioObjectID> = []
    private var listeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress)] = []
    private var watchedOutput: AudioObjectID?
    private var tokens: [any NSObjectProtocol] = []
    private var isAsleep = false
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.look() }

    init(report: @escaping @Sendable (AudioSituation) -> Void) {
        self.report = report
    }

    func begin() {
        queue.async { [self] in
            let system = AudioObjectID(kAudioObjectSystemObject)
            for selector in [
                kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
                kAudioHardwarePropertyProcessObjectList,
            ] { listen(to: selector, of: system) }
            let center = NSWorkspace.shared.notificationCenter
            for (name, sleeps) in [(NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false)]
            {
                tokens.append(
                    center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                        guard let self else { return }
                        queue.async {
                            self.isAsleep = sleeps
                            self.look()
                        }
                    })
            }
            // Core Audio does not report reliably when an app starts or stops to record.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.look() }
            timer.activate()
            self.timer = timer
            let recorderTimer = DispatchSource.makeTimerSource(queue: queue)
            recorderTimer.schedule(
                deadline: .now(), repeating: HearingRules().dictationEndIsNoticedWithin / .seconds(1),
                leeway: .milliseconds(20))
            recorderTimer.setEventHandler { [weak self] in self?.lookForRecorders() }
            recorderTimer.activate()
            self.recorderTimer = recorderTimer
        }
    }

    func end() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            recorderTimer?.cancel()
            recorderTimer = nil
            for var listener in listeners {
                AudioObjectRemovePropertyListenerBlock(listener.object, &listener.address, queue, changed)
            }
            listeners = []
            tokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            tokens = []
        }
    }

    private func look() {
        guard timer != nil || !tokens.isEmpty else { return }
        // A sound that begins has to be noticed at once and not with the next second.
        let output = try? AudioHardwareSystem.shared.defaultOutputDevice?.id
        if output != watchedOutput {
            watchedOutput = output
            if let output { listen(to: kAudioDevicePropertyDeviceIsRunningSomewhere, of: output) }
        }
        report(CoreAudioSystem.situation(isAsleep: isAsleep))
    }

    /// Reads only these two flags of each app, because a look at everything takes longer.
    private func lookForRecorders() {
        let (new, playing) = (CoreAudioSystem.recorders(), CoreAudioSystem.players())
        guard new != recorders || playing != players else { return }
        recorders = new
        players = playing
        look()
    }

    private func listen(to selector: AudioObjectPropertySelector, of object: AudioObjectID) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard !listeners.contains(where: { $0.object == object && $0.address.mSelector == selector }) else { return }
        if AudioObjectAddPropertyListenerBlock(object, &address, queue, changed) == noErr {
            listeners.append((object, address))
        }
    }
}
