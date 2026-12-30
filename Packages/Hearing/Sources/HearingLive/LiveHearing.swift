import Core
import Downloads
import Foundation
import Hearing
import Synchronization

/// Listens to the microphone, on this Mac only. Audio stays in memory and is never written or logged.
///
/// Everything that happens goes through one inbox and is handled in order; only `stop` acts at once.
public actor LiveHearing: ListeningControl, VoiceEnrollment {
    enum Input: Sendable {
        case audio(UUID, CapturedAudio)
        /// The device is gone.
        case captureEnded(UUID)
        case situation(AudioSituation)
        case key(isDown: Bool)
    }

    /// One call of `start`.
    struct Run: Sendable {
        let id = UUID()
        let events: AsyncThrowingStream<HearingEvent, any Error>.Continuation
    }

    struct OpenMicrophone {
        let id = UUID()
        let capture: any AudioCapture
        let microphone: Microphone?
        let hasReference: Bool
        var lastAudio: ContinuousClock.Instant
        /// What it recorded before the last audio of the one it replaces was handled.
        var waiting: [CapturedAudio] = []
    }

    let audio: any AudioSystem
    let models: any HearingModelSource
    let voiceprints: any VoiceprintStore
    let rules: HearingRules
    private let known: KnownApps
    nonisolated let snapshot: Broadcast<ListeningSnapshot>
    nonisolated let level = Broadcast<Float>(0, keepsOnlyLatest: true)
    let inbox: AsyncStream<Input>.Continuation
    /// Set at once by `start` and `stop`, so that their order counts and not when the actor gets to them.
    private let latestRun = Mutex<Run?>(nil)

    var mode: ListeningMode
    private var isMicrophoneOff = false
    var run: Run?
    /// Nil until the models for the current mode are loaded.
    var toolkit: HearingToolkit?
    private var loading: Task<Void, Never>?
    var prints: [Voiceprint] = []

    // Devices
    var situation: AudioSituation?
    private var watch: Task<Void, Never>?
    var calls: CallDetector
    var dictations: DictationDetector
    var listensDuringCall = false
    var microphone: OpenMicrophone?
    /// The one in use is closed when this one delivers, and this one takes over when all audio of the other is
    /// handled. So nothing is lost in between, however far behind Gallium is.
    var nextMicrophone: OpenMicrophone?
    var lastPlayed: ContinuousClock.Instant?
    /// The same for other apps only.
    var lastPlayedByOthers: ContinuousClock.Instant?
    var canTap = true
    var isOwnVoiceAudible = false
    var silentReference = 0
    var isReferenceMissing = false
    /// The recording of the Mac was audible once, so there is access to system audio.
    var hasHeardMac = false
    /// Gallium's own voice, as the app played it.
    var own = OwnReference()
    /// What the microphone recorded while the own voice for the same moment may still be on its way.
    var early: [CapturedAudio] = []
    var enrollment: (any AudioCapture)?
    var isEnrolling = false
    /// A language that the user does not speak.
    var languageToSkip: Locale.Language?

    // Speech
    var chain: ListeningChain?
    var segmenter: SpeechSegmenter
    var recent: [Float] = []
    var speech: Speech?
    /// Until its last word is over.
    var dictation: Dictation?
    var isKeyDown = false
    var recognition: Task<Void, Never>?
    var isRecognizing = false
    /// Finished speech whose text is still missing.
    var unfinished = 0

    /// - Parameters:
    ///   - folder: Where the models are kept, about 510 MB.
    ///   - speech: The models that understand speech, in the same folder. Without it always the standard.
    ///   - voiceprintService: The name of the Keychain item with the voiceprints.
    ///   - notCalls: Bundle identifiers of more apps that record and play all the time without being a call.
    public init(
        mode: ListeningMode = .whileKeyHeld,
        folder: URL = .applicationSupportDirectory.appending(path: "Gallium/Models"),
        speech: LiveSpeechModels? = nil, voiceprintService: String = "app.getgallium.Gallium.voice",
        notCalls: Set<String> = []
    ) {
        var known = KnownApps.all
        known.notCalls.formUnion(notCalls)
        self.init(
            mode: mode, audio: CoreAudioSystem(),
            models: FluidModels(folder: folder, speech: speech ?? LiveSpeechModels(folder: folder)),
            voiceprints: KeychainVoiceprintStore(service: voiceprintService), rules: HearingRules(),
            known: known)
    }

    init(
        mode: ListeningMode, audio: any AudioSystem, models: any HearingModelSource,
        voiceprints: any VoiceprintStore, rules: HearingRules, known: KnownApps = KnownApps()
    ) {
        self.mode = mode
        self.audio = audio
        self.models = models
        self.voiceprints = voiceprints
        self.rules = rules
        self.known = known
        snapshot = Broadcast(ListeningSnapshot(mode: mode))
        calls = CallDetector(rules: rules, ignored: known.notCalls)
        dictations = DictationDetector(rules: rules, known: known)
        segmenter = SpeechSegmenter(rules: rules)
        let (inputs, inbox) = AsyncStream<Input>.makeStream()
        self.inbox = inbox
        Task { [weak self] in
            for await input in inputs { await self?.handle(input) }
        }
    }

    deinit {
        inbox.finish()
        watch?.cancel()
        microphone?.capture.close()
        nextMicrophone?.capture.close()
    }

    // MARK: UtteranceSource

    public nonisolated func start() -> AsyncThrowingStream<HearingEvent, any Error> {
        let (stream, events) = AsyncThrowingStream<HearingEvent, any Error>.makeStream()
        let run = Run(events: events)
        let previous = latestRun.withLock { latest in
            defer { latest = run }
            return latest
        }
        previous?.events.finish()
        events.onTermination = { [weak self] reason in
            guard case .cancelled = reason else { return }
            Task { await self?.abandon(run.id) }
        }
        Task { await begin(run) }
        return stream
    }

    public func stop() async {
        let last = latestRun.withLock { latest in
            defer { latest = nil }
            return latest
        }
        last?.events.finish()
        end()
    }

    private func abandon(_ id: UUID) async {
        if latestRun.withLock({ $0?.id }) == id { await stop() }
    }

    private func begin(_ run: Run) async {
        guard latestRun.withLock({ $0?.id }) == run.id else { return }
        closeMicrophones()
        self.run = run
        guard await audio.mayUseMicrophone() else { return fail(Problem.permissionMissing(.microphone), run.id) }
        guard self.run?.id == run.id else { return }
        prepare()
    }

    /// Releases everything at once. A call that is running is still watched, to know when it ends.
    private func end() {
        run = nil
        loading?.cancel()
        loading = nil
        toolkit = nil
        own = OwnReference()
        isKeyDown = false
        closeMicrophones()
        dictation = nil
        enrollment?.close()
        endWatchIfIdle()
        publish()
    }

    func fail(_ error: any Error, _ id: UUID) {
        guard run?.id == id else { return }
        let failed = run
        latestRun.withLock { if $0?.id == id { $0 = nil } }
        end()
        failed?.events.finish(
            throwing: error is Problem ? error : Problem.unexpected(detail: "hearing, \(type(of: error))"))
    }

    // MARK: ListeningControl

    public nonisolated func snapshots() -> AsyncStream<ListeningSnapshot> { snapshot.stream() }
    public nonisolated func levels() -> AsyncStream<Float> { level.stream() }

    public func setMode(_ mode: ListeningMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        listensDuringCall = false
        if run != nil { prepare() } else { endWatchIfIdle() }
        publish()
    }

    /// The models stay as the mode needs them, so that switching on again takes no time.
    public func setMicrophone(isOff: Bool) {
        guard isMicrophoneOff != isOff else { return }
        isMicrophoneOff = isOff
        if isOff {
            isKeyDown = false
            closeMicrophones()
        }
        updateMicrophone()
    }

    /// Whether the microphone may be open without the key.
    var isAlwaysOn: Bool { mode == .always && !isMicrophoneOff }

    public func talk(_ isDown: Bool) { inbox.yield(.key(isDown: isDown)) }

    public func ownVoice(isAudible: Bool) {
        isOwnVoiceAudible = isAudible
        silentReference = 0
    }

    /// What Gallium plays, so that it can take its own voice out of the microphone even without access to system audio.
    public func played(_ sound: OwnSound) {
        if run != nil, mode == .always { own.add(sound) }
    }

    public func listenDuringCall() {
        listensDuringCall = calls.isInCall
        // The app of the call uses the microphone too.
        if listensDuringCall { dictations.ignoreCurrent() }
        updateMicrophone()
    }

    // MARK: Getting ready

    /// Loads what the mode needs, then listens.
    func prepare() {
        guard let run else { return }
        loading?.cancel()
        toolkit = nil
        updateMicrophone()
        loading = Task {
            do {
                // The talk key needs no voice ID, so there it is only shown.
                prints = mode == .always ? try voiceprints.load() : (try? voiceprints.load()) ?? []
                var parts: Set<ModelPart> = [.detector, .recognizer]
                if mode == .always { parts.insert(.canceller) }
                if mode == .always, !prints.isEmpty { parts.insert(.embedder) }
                let loaded = try await models.load(parts) { run.events.yield(.preparing(progress: $0)) }
                guard !Task.isCancelled, self.run?.id == run.id else { return }
                toolkit = loaded
                beginWatch()
                run.events.yield(.ready)
                updateMicrophone()
            } catch {
                if !Task.isCancelled { fail(error, run.id) }
            }
        }
    }

    private func handle(_ input: Input) async {
        switch input {
        case .audio(let id, let piece): await take(piece, from: id)
        case .captureEnded(let id): await captureEnded(id)
        case .situation(let situation): adopt(situation)
        case .key(let isDown): await keyChanged(isDown)
        }
    }

    // MARK: The situation

    private func beginWatch() {
        guard watch == nil else { return }
        let situations = audio.situations()
        watch = Task { [inbox] in
            for await situation in situations { inbox.yield(.situation(situation)) }
        }
    }

    /// While a call or dictation runs it goes on, also after `stop`: someone has to notice the end. A new watch would
    /// take an app that already records for one that always does.
    private func endWatchIfIdle() {
        guard run == nil, mode == .whileKeyHeld || !calls.isInCall && !dictations.isDictating else { return }
        watch?.cancel()
        watch = nil
        situation = nil
        calls = CallDetector(rules: rules, ignored: known.notCalls)
        dictations = DictationDetector(rules: rules, known: known)
        listensDuringCall = false
    }

    private func adopt(_ new: AudioSituation) {
        // One that was still on its way when the watch ended.
        guard watch != nil else { return }
        // It was audible up to this moment.
        if new.playsOnSpeakers || situation?.playsOnSpeakers == true { lastPlayed = new.time }
        if (new.processes + (situation?.processes ?? [])).contains(where: \.playsSound) {
            lastPlayedByOthers = new.time
        }
        situation = new
        let lastCall = calls.number
        calls.update(new)
        dictations.update(new)
        // It was said about one call only.
        if !calls.isInCall || calls.number != lastCall { listensDuringCall = false }
        // Nobody sees the key go up during sleep.
        if new.isAsleep { isKeyDown = false }
        if !new.playsOnSpeakers { canTap = true }
        endWatchIfIdle()
        updateMicrophone()
    }

    var pause: ListeningPause? {
        guard mode == .always else { return nil }
        if calls.isInCall, !listensDuringCall { return .call }
        guard run != nil, let situation else { return nil }
        if situation.isAsleep { return .asleep }
        if situation.microphone == nil { return .noMicrophone }
        return dictations.isDictating ? .dictation : nil
    }

    var echo: EchoHandling {
        guard isAlwaysOn, microphone != nil, situation?.playsOnSpeakers == true else { return .notNeeded }
        return !canTap || isReferenceMissing || toolkit?.canceller == nil ? .noSystemAudio : .cancelling
    }

    func publish(_ last: SpeechSummary? = nil) {
        let voices = VoiceCheck(prints, microphone: situation?.microphone, rules: rules)
        if snapshot.value.echo != echo { HearingLog.echo(echo, knowsMac: hasHeardMac) }
        snapshot.send(
            ListeningSnapshot(
                mode: mode, microphone: situation?.microphone, isMicrophoneOpen: microphone != nil || enrollment != nil,
                pause: pause, echo: echo,
                voiceID: voices.state, lastSpeech: last ?? snapshot.value.lastSpeech,
                isInCall: mode == .always && calls.isInCall, isVoiceprintOld: voices.isOld))
    }
}
