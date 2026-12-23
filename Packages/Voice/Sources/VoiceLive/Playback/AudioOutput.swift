import AVFAudio
import Synchronization

/// Asks for the next samples: mono, at `PlaybackQueue.sampleRate`. Runs on the audio thread.
typealias SoundSource = @Sendable (UnsafeMutableBufferPointer<Float>, _ hostTime: UInt64) -> Void

/// The seam under the player: the speaker of the Mac, or a buffer in tests.
protocol AudioOutput: Sendable {
    func start(_ source: @escaping SoundSource) async throws
    func stop() async
}

/// The engine that carries the sound from the player to an output. Shared with the tests, which render it to memory.
final class SpeechGraph {
    let engine = AVAudioEngine()

    /// `offline` renders in this format, only when asked, and never touches an audio device.
    init(offline: AVAudioFormat? = nil, source: @escaping SoundSource) throws {
        if let offline {
            try engine.enableManualRenderingMode(.offline, format: offline, maximumFrameCount: 4_096)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: PlaybackQueue.sampleRate, channels: 1) else {
            throw CocoaError(.featureUnsupported)
        }
        let node = AVAudioSourceNode(format: format) { _, timestamp, _, buffers in
            let time = timestamp.pointee
            let hostTime = time.mFlags.contains(.hostTimeValid) ? time.mHostTime : mach_absolute_time()
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                source(UnsafeMutableBufferPointer<Float>(buffer), hostTime)
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }
}

/// The current output device of the Mac. Follows the user to headphones and back.
actor DeviceOutput: AudioOutput {
    /// Starting an engine blocks for a while, so it gets its own thread.
    private let queue = DispatchSerialQueue(label: "app.getgallium.voice.output", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var graph: SpeechGraph?
    private var source: SoundSource?
    private var changes: (any NSObjectProtocol)?

    func start(_ source: @escaping SoundSource) throws {
        self.source = source
        try open()
    }

    func stop() {
        source = nil
        close()
    }

    /// The engine stops itself when the device changes. A new one asks the player for the next samples, so nothing of
    /// the answer is lost.
    private func reopen() async {
        for _ in 0..<5 where source != nil {
            close()
            if (try? open()) != nil { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func open() throws {
        guard let source else { return }
        let delay = Delay()
        let graph = try SpeechGraph { output, hostTime in source(output, hostTime + delay.ticks) }
        try graph.engine.start()
        delay.ticks = AVAudioTime.hostTime(forSeconds: graph.engine.outputNode.presentationLatency)
        self.graph = graph
        changes = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: nil
        ) { [weak self] _ in
            Task { await self?.reopen() }
        }
    }

    private func close() {
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
        graph?.engine.stop()
        graph = nil
    }
}

/// Host time between handing over a sample and hearing it.
private final class Delay: Sendable {
    private let value = Atomic<UInt64>(0)

    var ticks: UInt64 {
        get { value.load(ordering: .relaxed) }
        set { value.store(newValue, ordering: .relaxed) }
    }
}
