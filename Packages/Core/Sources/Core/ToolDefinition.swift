import CoreGraphics
import Foundation

/// How a tool is described to a model, for the local MCP server and for API function calling alike.
public struct ToolDefinition: Sendable, Equatable {
    public let name: String
    public let description: String
    /// JSON Schema of the arguments.
    public let inputSchema: JSONValue

    /// All Gallium tools.
    public static let all: [ToolDefinition] = [
        .init("look", "See the screen: a screenshot and the controls of the front app with their ids.", [:]),
        .init(
            "open_app", "Open an app or bring it to the front.",
            ["app": text("Name or bundle identifier, or \"browser\" and the like for the default one")], ["app"]),
        .init(
            "quit_app", "Quit an app. It asks by itself about unsaved changes.",
            ["app": text("Name or bundle identifier")], ["app"]),
        .init(
            "open_url", "Open a web address in a new tab. Uses the browser in front, otherwise the default one.",
            ["url": text("http or https address")], ["url"]),
        .init(
            "click", "Click a control. Prefer element over x and y.",
            target.merging(["kind": choice(ClickKind.self)]) { $1 }),
        .init(
            "type", "Type text into a control, or where the cursor is.",
            target.merging(["text": text("Text to type")]) { $1 }, ["text"]),
        .init("press", "Press a key or shortcut.", ["keys": text("For example cmd+n or return")], ["keys"]),
        .init(
            "scroll", "Scroll at a control, or in the front window.",
            target.merging(["direction": choice(ScrollDirection.self)]) { $1 }, ["direction"]),
        .init("ask", "Ask the user one short question.", ["question": text("The question")], ["question"]),
        .init(
            "plan",
            "Show the user your plan as a checklist, or tick off steps. Always send all steps, in the same words.",
            [
                "steps": .object([
                    "type": .string("array"), "minItems": .number(1), "maxItems": .number(Double(maxPlanSteps)),
                    "items": .object([
                        "type": .string("object"),
                        "properties": .object([
                            "text": text("A few words, in the language of the user"),
                            "done": .object(["type": .string("boolean")]),
                        ]),
                        "required": .array([.string("text"), .string("done")]),
                        "additionalProperties": .bool(false),
                    ]),
                ])
            ], ["steps"]),
    ]

    /// More would be no overview.
    static let maxPlanSteps = 15

    private init(
        _ name: String, _ description: String, _ properties: [String: JSONValue], _ required: [String] = []
    ) {
        self.name = name
        self.description = description
        inputSchema = .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required.map(JSONValue.string)),
            "additionalProperties": .bool(false),
        ])
    }

    private static let target: [String: JSONValue] = [
        "element": text("Id of a control from the last look"),
        "x": .object(["type": .string("number"), "description": .string("Pixels from the left of the screenshot")]),
        "y": .object(["type": .string("number"), "description": .string("Pixels from the top of the screenshot")]),
    ]

    private static func text(_ description: String) -> JSONValue {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func choice<T: CaseIterable & RawRepresentable>(_: T.Type) -> JSONValue where T.RawValue == String {
        .object(["type": .string("string"), "enum": .array(T.allCases.map { .string($0.rawValue) })])
    }
}

/// A tool request that is truncated, malformed or unknown. It is reported to the model and never executed.
public struct MalformedToolRequest: Error, Sendable, Equatable {
    public let reason: String
}

extension ToolCall {
    /// Checks a request strictly: unknown tools, unknown or missing arguments and wrong types all throw.
    public init(_ request: ToolRequest) throws(MalformedToolRequest) {
        guard let definition = ToolDefinition.all.first(where: { $0.name == request.name }) else {
            throw MalformedToolRequest(reason: "unknown tool")
        }
        let arguments = try Arguments(request.arguments, allowedBy: definition)
        switch request.name {
        case "look": self = .look
        case "open_app": self = .openApp(try arguments.text("app"))
        case "quit_app": self = .quitApp(try arguments.text("app"))
        case "open_url":
            guard let url = URL(string: try arguments.text("url")), let host = url.host(), !host.isEmpty,
                ["http", "https"].contains(url.scheme?.lowercased())
            else { throw MalformedToolRequest(reason: "url must be an http or https address") }
            self = .openURL(url)
        case "click":
            guard let target = try arguments.target() else {
                throw MalformedToolRequest(reason: "element, or x and y, required")
            }
            self = .click(target, try arguments.choice("kind") ?? .single)
        case "type": self = .type(try arguments.text("text"), into: try arguments.target())
        case "press": self = .press(try arguments.text("keys"))
        case "scroll":
            guard let direction: ScrollDirection = try arguments.choice("direction") else {
                throw MalformedToolRequest(reason: "direction required")
            }
            self = .scroll(direction, at: try arguments.target())
        case "ask": self = .ask(try arguments.text("question"))
        case "plan": self = .plan(try arguments.steps())
        default: throw MalformedToolRequest(reason: "unknown tool")
        }
    }
}

private struct Arguments {
    private let values: [String: JSONValue]

    init(_ json: String, allowedBy definition: ToolDefinition) throws(MalformedToolRequest) {
        // Models send nothing at all for tools without arguments.
        let source = json.isEmpty ? "{}" : json
        guard let values = try? JSONDecoder().decode([String: JSONValue].self, from: Data(source.utf8)) else {
            throw MalformedToolRequest(reason: "arguments are not a JSON object")
        }
        guard case .object(let schema) = definition.inputSchema, case .object(let known)? = schema["properties"],
            values.keys.allSatisfy({ known[$0] != nil })
        else { throw MalformedToolRequest(reason: "unknown argument") }
        self.values = values
    }

    func text(_ name: String) throws(MalformedToolRequest) -> String {
        guard case .string(let value)? = values[name], !value.isEmpty else {
            throw MalformedToolRequest(reason: "\(name) must be a non-empty string")
        }
        return value
    }

    func choice<T: RawRepresentable>(_ name: String) throws(MalformedToolRequest) -> T? where T.RawValue == String {
        guard values[name] != nil else { return nil }
        guard let value = T(rawValue: try text(name)) else {
            throw MalformedToolRequest(reason: "\(name) has an unknown value")
        }
        return value
    }

    func steps() throws(MalformedToolRequest) -> [PlanStep] {
        guard case .array(let items)? = values["steps"], (1...ToolDefinition.maxPlanSteps).contains(items.count) else {
            throw MalformedToolRequest(reason: "steps must be a list of 1 to \(ToolDefinition.maxPlanSteps)")
        }
        var steps: [PlanStep] = []
        for item in items {
            guard case .object(let step) = item, Set(step.keys) == ["text", "done"],
                case .string(let text)? = step["text"],
                !text.allSatisfy(\.isWhitespace), case .bool(let isDone)? = step["done"]
            else { throw MalformedToolRequest(reason: "every step needs a text and done") }
            steps.append(PlanStep(text, isDone: isDone))
        }
        return steps
    }

    func target() throws(MalformedToolRequest) -> ScreenTarget? {
        switch (values["element"], values["x"], values["y"]) {
        case (nil, nil, nil): return nil
        case (_?, nil, nil): return .element(try text("element"))
        case (nil, .number(let x)?, .number(let y)?): return .point(CGPoint(x: x, y: y))
        default: throw MalformedToolRequest(reason: "target must be either element or numbers x and y")
        }
    }
}
