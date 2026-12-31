import Hearing

/// A piece of recorded audio, one channel, -1 to 1.
struct CapturedAudio: Sendable {
    let microphone: [Float]
    /// What the Mac played at the same time, as many samples as the microphone. Nil if it was not recorded.
    let reference: [Float]?
    /// The reference is only what Gallium itself played, so other apps may have been audible too.
    var isReferenceOwn = false
    let sampleRate: Double
    /// When the first sample was recorded.
    let time: ContinuousClock.Instant
}

/// An open microphone. Everything it holds is released when `close` returns.
protocol AudioCapture: Sendable {
    /// Ends when the device is gone or after `close`.
    var audio: AsyncStream<CapturedAudio> { get }
    func close()
}

struct AudioOutput: Sendable, Equatable {
    /// Nobody but the user hears it, so there is no echo.
    let isHeadphones: Bool
    /// Some app has it open. It may still be silent.
    let isRunning: Bool
}

/// An app that uses audio.
struct AudioProcess: Sendable, Equatable {
    /// Empty if it has none.
    let bundleID: String
    let usesMicrophone: Bool
    let playsSound: Bool
    /// Tells apart those without a bundle identifier.
    var pid: Int32 = 0
}

/// The audio devices and apps at one moment.
struct AudioSituation: Sendable, Equatable {
    let time: ContinuousClock.Instant
    var microphone: Microphone?
    var output: AudioOutput?
    /// Without Gallium itself.
    var processes: [AudioProcess] = []
    var isAsleep = false

    var playsOnSpeakers: Bool { output.map { $0.isRunning && !$0.isHeadphones } ?? false }
}

/// Goes on until it is ended.
struct SituationWatching: Sendable {
    let end: @Sendable () -> Void
}

/// Everything Hearing needs from the audio hardware. Nothing above this opens a device.
protocol AudioSystem: Sendable {
    /// Asks the user the first time.
    func mayUseMicrophone() async -> Bool
    /// The current situation first, then every change and at least one every second while someone listens. An app that
    /// begins or ends to record is noticed within a quarter of a second.
    /// `report` is called at once, with nothing in between that a busy Mac could keep waiting: sound that is heard later
    /// must not get ahead of the app that makes it.
    func watch(_ report: @escaping @Sendable (AudioSituation) -> Void) -> SituationWatching
    /// Opens the current microphone, with what the Mac plays recorded in the same clock if asked for.
    func open(withReference: Bool) throws -> any AudioCapture
}

extension AudioSystem {
    /// For whoever does not hear anything meanwhile.
    func situations() -> AsyncStream<AudioSituation> {
        let (stream, continuation) = AsyncStream<AudioSituation>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let watching = watch { continuation.yield($0) }
        continuation.onTermination = { _ in watching.end() }
        return stream
    }
}
