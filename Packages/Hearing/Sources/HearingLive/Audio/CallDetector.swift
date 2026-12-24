import Foundation

/// Tells a call from other apps that use audio, without any permission: in a call one app records and plays at the
/// same time and keeps doing so. A video only plays, and an app that only records is for `DictationDetector`.
struct CallDetector {
    private(set) var isInCall = false
    private let rules: HearingRules
    /// Apps that look like a call but are none.
    private let ignored: Set<String>
    /// Since when it has looked different from `isInCall`.
    private var changedSince: ContinuousClock.Instant?
    private var isFirst = true

    init(rules: HearingRules, ignored: Set<String> = []) {
        self.rules = rules
        self.ignored = ignored
    }

    mutating func update(_ situation: AudioSituation) {
        let looksLikeCall = Self.callers(situation.processes).contains { !ignored.contains($0) }
        defer { isFirst = false }
        guard looksLikeCall != isInCall else {
            changedSince = nil
            return
        }
        let since = changedSince ?? situation.time
        changedSince = since
        // A call that was there before Gallium listened must not be recorded for even a moment.
        if (isFirst && looksLikeCall)
            || since.duration(to: situation.time) >= (looksLikeCall ? rules.callBeginsAfter : rules.callEndsAfter)
        {
            isInCall = looksLikeCall
            changedSince = nil
        }
    }

    /// Browsers and similar apps spread audio over helper processes, so these count as one app.
    private static func callers(_ processes: [AudioProcess]) -> Set<String> {
        func apps(_ uses: (AudioProcess) -> Bool) -> Set<String> {
            Set(processes.filter { uses($0) && !$0.bundleID.isEmpty }.map { app($0.bundleID) })
        }
        return apps(\.usesMicrophone).intersection(apps(\.playsSound))
    }

    static func app(_ bundleID: String) -> String {
        bundleID.range(of: ".helper", options: .caseInsensitive).map { String(bundleID[..<$0.lowerBound]) } ?? bundleID
    }
}
