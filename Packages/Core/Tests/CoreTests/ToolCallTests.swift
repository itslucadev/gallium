import Core
import CoreGraphics
import Foundation
import Testing

private func call(_ name: String, _ arguments: String) throws -> ToolCall {
    try ToolCall(ToolRequest(id: "1", name: name, arguments: arguments))
}

@Test func everyToolIsUnderstood() throws {
    let examples: [(String, String, ToolCall)] = [
        ("look", "", .look),
        ("open_app", #"{"app":"Safari"}"#, .openApp("Safari")),
        ("quit_app", #"{"app":"Safari"}"#, .quitApp("Safari")),
        (
            "plan", #"{"steps":[{"text":"Mail","done":true},{"text":"Notes","done":false}]}"#,
            .plan([PlanStep("Mail", isDone: true), PlanStep("Notes")])
        ),
        ("open_url", #"{"url":"https://example.com/a"}"#, .openURL(URL(string: "https://example.com/a")!)),
        ("click", #"{"element":"e7"}"#, .click(.element("e7"), .single)),
        ("click", #"{"x":10,"y":20.5,"kind":"double"}"#, .click(.point(CGPoint(x: 10, y: 20.5)), .double)),
        ("type", #"{"text":"Grüße\n"}"#, .type("Grüße\n", into: nil)),
        ("press", #"{"keys":"cmd+n"}"#, .press("cmd+n")),
        ("scroll", #"{"direction":"down","element":"e1"}"#, .scroll(.down, at: .element("e1"))),
        ("ask", #"{"question":"Which one?"}"#, .ask("Which one?")),
    ]
    for (name, arguments, expected) in examples { #expect(try call(name, arguments) == expected) }
    #expect(Set(examples.map(\.0)) == Set(ToolDefinition.all.map(\.name)))
}

@Test(arguments: [
    ("shell", "{}"),
    ("open_app", #"{"app":"Saf"#),
    ("open_app", "{}"),
    ("open_app", #"{"app":7}"#),
    ("open_app", #"{"app":"Mail","force":true}"#),
    ("open_url", #"{"url":"file:///etc/passwd"}"#),
    ("open_url", #"{"url":"javascript:alert(1)"}"#),
    ("click", "{}"),
    ("click", #"{"x":10}"#),
    ("click", #"{"element":"e1","x":1,"y":2}"#),
    ("click", #"{"element":"e1","kind":"triple"}"#),
    ("type", "[]"),
    ("plan", #"{"steps":[]}"#),
    ("plan", #"{"steps":["Mail"]}"#),
    ("plan", #"{"steps":[{"text":" ","done":false}]}"#),
    ("plan", #"{"steps":[{"text":"Mail"}]}"#),
    ("scroll", #"{"direction":"sideways"}"#),
])
func malformedRequestsNeverBecomeACall(name: String, arguments: String) {
    #expect(throws: MalformedToolRequest.self) { try call(name, arguments) }
}
