/// Tells when another app takes down what the user says, without any permission: it uses the microphone and began to
/// while Gallium was watching. An app that always has it open is no reason to be quiet. A call looks the same at first;
/// `CallDetector` decides that, and it counts first.
struct DictationDetector {
    private struct Recorder {
        let since: ContinuousClock.Instant
        /// It tells nothing about a dictation until it closes the microphone.
        var isPermanent: Bool
    }

    private(set) var isDictating = false
    private let rules: HearingRules
    private let known: KnownApps
    private var recorders: [String: Recorder] = [:]
    /// When those that had the microphone open for too long closed it.
    private var closed: [String: ContinuousClock.Instant] = [:]
    private var isFirst = true

    init(rules: HearingRules, known: KnownApps = KnownApps()) {
        self.rules = rules
        self.known = known
    }

    mutating func update(_ situation: AudioSituation) {
        let now = situation.time
        let apps = Set(situation.processes.filter(\.usesMicrophone).map(Self.app)).filter(known.mayDictate)
        for (app, recorder) in recorders where !apps.contains(app) {
            // Open at the first look alone proves nothing: it may have been a dictation.
            if recorder.isPermanent, recorder.since.duration(to: now) >= limit(of: app) { closed[app] = now }
            recorders[app] = nil
        }
        closed = closed.filter { $0.value.duration(to: now) <= rules.permanentReopensWithin }
        for app in apps {
            let isOld = closed[app] != nil || isFirst && !known.onlyDictate.contains(app)
            var recorder = recorders[app] ?? Recorder(since: now, isPermanent: isOld)
            if recorder.since.duration(to: now) >= limit(of: app) { recorder.isPermanent = true }
            recorders[app] = recorder
        }
        isFirst = false
        decide()
    }

    /// The user wants to be heard beside the apps that use the microphone now.
    mutating func ignoreCurrent() {
        for app in recorders.keys { recorders[app]?.isPermanent = true }
        decide()
    }

    private mutating func decide() { isDictating = recorders.values.contains { !$0.isPermanent } }

    private func limit(of app: String) -> Duration {
        known.onlyDictate.contains(app) ? rules.longestKnownDictation : rules.longestDictation
    }

    /// Command line tools have no name, so each one counts for itself.
    private static func app(_ process: AudioProcess) -> String {
        process.bundleID.isEmpty ? "process \(process.pid)" : CallDetector.app(process.bundleID)
    }
}
