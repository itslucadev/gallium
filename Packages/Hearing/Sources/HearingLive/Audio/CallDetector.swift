import Foundation

/// Tells a call from other apps that use audio, without any permission: in a call one app records and plays at the
/// same time and keeps doing so. A video only plays, and an app that only records is for `DictationDetector`.
struct CallDetector {
    private(set) var isInCall = false
    /// Grows with every call, also when one follows another without a gap.
    private(set) var number = 0
    /// Who makes the current call.
    private var callers: Set<String> = []
    /// Since when only others look like a call.
    private var othersSince: ContinuousClock.Instant?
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
        let current = Self.callers(situation.processes).subtracting(ignored)
        let looksLikeCall = !current.isEmpty
        defer { isFirst = false }
        guard looksLikeCall != isInCall else {
            changedSince = nil
            if isInCall { follow(current, at: situation.time) }
            return
        }
        othersSince = nil
        let since = changedSince ?? situation.time
        changedSince = since
        // A call that was there before Gallium listened must not be recorded for even a moment.
        if (isFirst && looksLikeCall)
            || since.duration(to: situation.time) >= (looksLikeCall ? rules.callBeginsAfter : rules.callEndsAfter)
        {
            isInCall = looksLikeCall
            changedSince = nil
            begin(current)
        }
    }

    /// The next call may begin in another app before the end of the last one was noticed.
    private mutating func follow(_ current: Set<String>, at time: ContinuousClock.Instant) {
        guard current.isDisjoint(with: callers) else {
            othersSince = nil
            return
        }
        let since = othersSince ?? time
        othersSince = since
        if since.duration(to: time) >= rules.callBeginsAfter { begin(current) }
    }

    private mutating func begin(_ current: Set<String>) {
        callers = current
        othersSince = nil
        if !current.isEmpty { number += 1 }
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
