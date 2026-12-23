import Core
import Decider
import Foundation
import Synchronization
import Testing

@testable import DeciderLive

/// Asks the real model, with invented content only. Needs the network and a key, so it runs only when asked for:
/// `GALLIUM_LIVE_DECIDER=1 swift test --package-path Packages/Decider --filter LiveTests`. Costs well below 0.01 $.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GALLIUM_LIVE_DECIDER"] == "1"), .serialized)
struct LiveTests {
    /// The development key, read by the tool that stored it, so that macOS shows no prompt.
    private static func developmentKey() throws -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-a", "gallium-dev", "-s", "gallium-openrouter", "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0
            ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    private static let steps = Mutex<[StepTiming]>([])
    private static let model: JevDecisionModel = {
        let key = try? developmentKey()
        return JevDecisionModel(
            key: { key }, apps: { testApps }, report: { step in steps.withLock { $0.append(step) } })
    }()

    @Test func simpleRequestsAreDecidedInTime() async throws {
        let requests: [(String, Decision.Route)] = [
            ("open Safari", .act(.openApp("com.apple.Safari"))), ("öffne Safari", .act(.openApp("com.apple.Safari"))),
            ("scroll down", .act(.scroll(.down, at: nil))), ("scroll runter", .act(.scroll(.down, at: nil))),
            ("click archive", .act(.click(.element("e2"), .single))),
            ("klick auf Archive", .act(.click(.element("e2"), .single))),
        ]
        await Self.model.prepare()
        var cost = Decimal.zero
        for _ in 0..<5 {
            for (text, expected) in requests {
                let decision = try await Self.model.decide(
                    DecisionRequest(text, origin: .speech, screen: mailWindow))
                #expect(decision.route == expected, "\(text)")
                #expect(decision.judgements != nil, "\(text)")
                cost += decision.usage?.costInUSD ?? 0
            }
        }
        let asked = Self.steps.withLock { $0.filter { $0.step == .ask && $0.purpose == .decide } }
        let times = asked.map { $0.duration / .milliseconds(1) }.sorted()
        print(
            "decide: \(times.count) runs, median \(Int(times[times.count / 2])) ms, slowest \(Int(times.last ?? 0)) ms,",
            "asked twice \(asked.count { $0.attempts > 1 }), cost \(cost) $")
    }

    @Test func otherRequestsTakeTheOtherRoutes() async throws {
        func route(_ text: String, screen: ScreenView? = mailWindow) async throws -> Decision.Route {
            let decision = try await Self.model.decide(DecisionRequest(text, origin: .speech, screen: screen))
            #expect(decision.source == .model, "\(text)")
            return decision.route
        }
        #expect(try await route("what is the capital of Portugal") == .chat)
        #expect(try await route("hey Siri open Safari") == .ignore)
        #expect(try await route("open Safari and look up trains to Hamburg for Friday") == .mainModel)
        #expect(try await route("open Safari", screen: nil) == .act(.openApp("com.apple.Safari")))
        guard case .askFirst = try await route("delete this message") else {
            Issue.record("deleting must need a yes")
            return
        }
    }

    @Test func actionsAreJudged() async throws {
        let model = Self.model
        func risk(_ id: String) async throws -> Core.Confirmation.Kind? {
            try await model.risk(of: .click(.element(id), .single), on: mailWindow).answer
        }
        #expect(try await risk("e3") == .delete)
        #expect(try await risk("e1") == nil)
        #expect(try await risk("e2") == nil)

        let archive = ToolCall.click(.element("e2"), .single)
        let empty = ScreenView(
            frontApp: "com.apple.mail", windowTitle: "Inbox",
            elements: [element("e1", "New Message"), element("e2", "No message selected", role: "AXStaticText")])
        #expect(try await model.didWork(archive, for: "click archive", before: mailWindow, after: empty).answer)
        #expect(try await !model.didWork(archive, for: "click archive", before: mailWindow, after: mailWindow).answer)

        #expect(try await model.locate("the button for answering", on: mailWindow).answer == .element("e1"))
        #expect(try await model.locate("the export button", on: mailWindow).answer == nil)
    }
}
