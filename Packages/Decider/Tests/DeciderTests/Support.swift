import Core
import CoreGraphics
import Decider
import Foundation
import LocalModel
import Synchronization

@testable import DeciderLive

/// Answers requests by their number, starting at 1, and keeps them.
final class StubTransport: Transport {
    typealias Handler = @Sendable (Int) async throws -> (body: Data, status: Int)
    private let handler: Handler
    private let next: StubTransport?
    private let sent = Mutex<[URLRequest]>([])

    /// - Parameter next: Answers what is sent over a fresh connection. Without it, this one does.
    init(next: StubTransport? = nil, _ handler: @escaping Handler) {
        self.next = next
        self.handler = handler
    }

    convenience init(_ answers: Answers) { self.init { _ in (answers.data, 200) } }

    func fresh() -> any Transport { next ?? self }

    var requests: [URLRequest] { sent.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        let number = sent.withLock {
            $0.append(request)
            return $0.count
        }
        return try await handler(number)
    }

    /// Waits until it is cancelled, like a service that never answers.
    static func never() async throws -> (body: Data, status: Int) {
        try await Task.sleep(for: .seconds(600))
        throw URLError(.timedOut)
    }
}

/// A reply of the model, "open Safari" unless changed.
struct Answers {
    var model = "typesafe/jev-1.16-20261216"
    var yesNo = [
        "for_me": 0.97, "other_assistant": 0, "task": 1, "simple": 1, "risky": 0, "worked": 0.99, "listed": 0.98,
        "exactly": 0.99,
    ]
    var choices: [String: (String, Double)] = [
        "action": ("open_app", 1), "app": ("Safari", 1), "target": ("e1", 0.77), "kind": ("other", 0.9),
    ]

    func with(_ yesNo: [String: Double] = [:], _ choices: [String: (String, Double)] = [:]) -> Answers {
        var copy = self
        copy.yesNo.merge(yesNo) { $1 }
        copy.choices.merge(choices) { $1 }
        return copy
    }

    static func clicking(_ id: String, _ probability: Double = 1) -> Answers {
        Answers().with([:], ["action": ("click", 1), "target": (id, probability)])
    }

    var data: Data {
        var answers: [String: JSONValue] = yesNo.mapValues {
            .object(["type": .string("noul"), "noul": .number($0)])
        }
        for (question, (option, probability)) in choices {
            answers[question] = .object([
                "type": .string("choice"), "choice": .string(option), "confidence": .number(probability),
                "probabilities": .object([option: .number(probability)]),
            ])
        }
        let usage = JSONValue.object(["input_tokens": .number(1804), "output_tokens": .number(180)])
        // Encoding a JSONValue cannot fail for finite numbers.
        return try! JSONEncoder().encode(
            JSONValue.object(["model": .string(model), "answers": .object(answers), "usage": usage]))
    }
}

let testApps = [
    InstalledApp(bundleIdentifier: "com.apple.Safari", name: "Safari"),
    InstalledApp(bundleIdentifier: "com.apple.mail", name: "Mail"),
    InstalledApp(bundleIdentifier: "com.apple.iCal", name: "Calendar", otherNames: ["Kalender"]),
]

func element(_ id: String, _ label: String, role: String = "AXButton", x: Double = 0, isSecure: Bool = false)
    -> ScreenElement
{
    ScreenElement(
        id: id, role: role, label: label, frame: CGRect(x: x, y: 0, width: 50, height: 20), isSecure: isSecure)
}

let mailWindow = ScreenView(
    frontApp: "com.apple.mail", windowTitle: "Minutes from Tuesday",
    elements: [
        element("e1", "Reply"), element("e2", "Archive", x: 100), element("e3", "Delete", x: 200),
        element("e4", "Robin Example", role: "AXStaticText"), element("e5", "", x: 300),
        element("e6", "Account password", role: "AXTextField", x: 400, isSecure: true),
    ])

/// Steps are far apart, so a busy Mac changes nothing about the result.
let patientRules = {
    var rules = DecisionRules()
    rules.repeatAfter = .seconds(300)
    rules.giveUpAfter = .seconds(300)
    rules.waitForStep = .seconds(300)
    return rules
}()

func makeModel(
    _ transport: StubTransport, key: @escaping @Sendable () throws -> String? = { "test-key" },
    rules: DecisionRules = patientRules, local: (any StepModel)? = nil,
    report: @escaping @Sendable (StepTiming) -> Void = { _ in }
) -> JevDecisionModel {
    JevDecisionModel(key: key, apps: { testApps }, local: local, report: report, transport: transport, rules: rules)
}

func body(of request: URLRequest?) throws -> [String: JSONValue] {
    let value = try JSONDecoder().decode(JSONValue.self, from: request?.httpBody ?? Data())
    guard case .object(let fields) = value else { throw Problem.stuck }
    return fields
}

extension JSONValue {
    subscript(_ key: String) -> JSONValue? {
        if case .object(let fields) = self { fields[key] } else { nil }
    }

    var keys: Set<String> {
        if case .object(let fields) = self { Set(fields.keys) } else { [] }
    }
}
