import Core
import Decider
import LocalModel
import Testing

@testable import DeciderLive

private let window = ScreenView(
    frontApp: "com.apple.Safari",
    elements: [
        element("b1", "Send"), element("b2", "Save"), element("b3", "Don't Save"), element("b4", "Entwürfe"),
        element("b5", "Calendar"), element("b6", "More"), element("b7", "More", x: 100),
        element("f8", "Suchen", role: "AXTextField"), element("f9", "Subject: dear Robin", role: "AXTextField"),
        element("f10", "", role: "AXTextArea"), element("s", "Password", role: "AXTextField", isSecure: true),
        element("r11", "Robin: Minutes from Tuesday", role: "AXRow"), element("b12", "Mail to all"),
        element("b13", "Delete"), element("r14", "Return of the chair", role: "AXRow"),
    ], cursor: "f10")
private let reader = StepReader(window)

private func call(_ request: String, _ answer: String, _ probability: Double = 0.95) -> ToolCall? {
    reader.step(
        StepAnswer(answer, probability: probability), for: request,
        apps: testApps + [InstalledApp(bundleIdentifier: "app.robin", name: "Robin")])?.call
}

private func click(_ id: String, _ kind: ClickKind = .single) -> ToolCall { .click(.element(id), kind) }

@Suite struct StepReaderTests {
    @Test func theListHoldsNamesButNotWhatIsInFields() {
        #expect(reader.list[0] == "button Send")
        #expect(reader.list[8] == "field Subject")
        #expect(reader.list[9] == "field text")
        #expect(reader.list[10] == "item Robin: Minutes from Tuesday")
        #expect(!reader.list.contains { $0.contains("Password") || $0.contains("dear") })
    }

    @Test(arguments: [
        ("click on the subject field", "click 009", click("f9")),
        ("klick auf das Suchfeld", "click 008", click("f8")),
        ("geh zu den Entwürfen", "click 004", click("b4")),
        ("click save", "click 002", click("b2")),
        ("click on Robin, please", "click 011", click("r11")),
        ("double click robin", "double 011", click("r11", .double)),
        ("Rechtsklick auf Entwürfe", "right 004", click("b4", .right)),
    ])
    func clicksWhatIsNamed(request: String, answer: String, right: ToolCall) {
        #expect(call(request, answer) == right)
    }

    @Test(arguments: [
        // Another control than the named one, or one that is not in the list.
        ("click save", "click 001"), ("click save", "click 099"), ("click save", "click 000"),
        ("click delete", "click 001"), ("klick auf das Betrefffeld", "click 009"),
        // Two of this name, two fields, a button of the name of an app.
        ("click more", "click 006"), ("click the text field", "click 010"), ("open calendar", "click 005"),
        // More, less or nothing.
        ("click save and then send", "click 002"), ("don't click save", "click 003"), ("click on the", "click 001"),
        ("click save if it is done", "click 002"), ("I like the save thing", "click 002"),
        ("klick nicht auf Entwürfe", "click 004"), ("click it", "click 001"), ("click save, no wait", "click 002"),
        // Another kind of click, several steps, another answer.
        ("click robin", "double 011"), ("double click robin", "click 011"), ("click save", "click 002\nclick 001"),
        // Part of the name of a button may say the opposite, and an app may be meant.
        ("click don", "click 003"), ("click mail", "click 012"), ("geh zu Robin", "click 011"),
        ("press delete", "click 013"), ("hit return", "click 014"),
        ("click save, I mean send", "click 002"),
        ("click save", "tell done"), ("click save", ""), ("click save", "click"),
    ])
    func leavesTheRestToTheMainModel(request: String, answer: String) {
        #expect(call(request, answer) == nil)
    }

    @Test func anUnsureAnswerDoesNotCount() {
        #expect(call("click save", "click 002", 0.6) != nil)
        #expect(call("click save", "click 002", 0.4) == nil)
        #expect(call("klick auf Entwürfe", "click 004", 0.4) == nil)
    }

    @Test(arguments: [
        ("type hello world into the subject field", "set 009 hello world", "hello world", "f9"),
        ("Tippe Hallo Welt ins Suchfeld.", "set 008 hallo welt", "Hallo Welt", "f8"),
        ("gib Rechnung März in das Suchfeld ein", "set 008 Rechnung März", "Rechnung März", "f8"),
        ("Type see you tomorrow.", "type see you tomorrow.", "see you tomorrow", "f10"),
        ("gib Hallo ein", "type Hallo", "Hallo", "f10"),
        ("Tippe-Rechnung vom Januar.", "type Rechnung vom Januar", "Rechnung vom Januar", "f10"),
        // A question mark belongs to the text, but not that of "Can you".
        ("Type how are you?", "type how are you", "how are you?", "f10"),
        ("Can you type hello?", "type hello", "hello", "f10"),
        ("tippe mal Hallo", "type Hallo", "Hallo", "f10"),
        ("type save the date", "type save the date", "save the date", "f10"),
        // The model left out the field.
        ("type hello into the subject", "type hello", "hello", "f9"),
        ("type rock in the subject", "set 009 rock", "rock", "f9"),
    ])
    func typesWordForWordWhatWasSaid(request: String, answer: String, text: String, field: String) {
        #expect(call(request, answer) == .type(text, into: .element(field)))
    }

    @Test(arguments: [
        // Not what was said, too much or too little of it.
        ("type hello", "type Hello, how are you"), ("type hello world", "type hello"),
        ("type hello world", "type world"),
        ("type hello into the subject", "type hello into the subject"),
        ("gib zwei bei Subject ein", "type zwei bei Subject"), ("type two for the subject", "type two for the subject"),
        ("type hello into the subject", "set 009 hello into"),
        // Another field, a button, the wrong focus.
        ("type hello into the subject", "set 008 hello"), ("type hello into send", "set 001 hello"),
        ("type hello", "set 009 hello"),
        // A description of the text.
        ("type the date of tomorrow", "type the date of tomorrow"), ("tippe eine Antwort", "type eine Antwort"),
        ("tippe etwas Nettes", "type etwas Nettes"),
        ("type up a summary", "type up a summary"), ("type me a poem", "type me a poem"),
        ("tippe mir eine Antwort", "type mir eine Antwort"), ("type today's date", "type today's date"),
        ("type hello in French", "type hello in French"),
        ("type hello in capital letters", "type hello in capital letters"),
        ("tippe Hallo auf Französisch", "type Hallo auf Französisch"),
        // A correction, or a word that may belong to the text.
        ("type Robin, I mean Robert", "type Robin, I mean Robert"),
        ("tippe Montag, ich meine Dienstag", "type Montag, ich meine Dienstag"),
        ("Type please call me back", "type call me back"), ("tippe bitte ruf an", "type ruf an"),
        // More than one step, or none.
        ("type hello, save it", "type hello, save it"), ("type hello save it", "type hello save it"),
        ("type hello and press return", "type hello and press return"), ("type hello then send", "type hello"),
        ("type hello, no wait", "type hello"), ("write Robin that I am late", "type I am late"),
        ("schreib Hallo", "type Hallo"), ("gib mir die Datei", "type mir die Datei"),
        ("tippe auf Senden", "type auf Senden"),
        ("type hello\nclick send", "type hello"),
    ])
    func typesNothingElse(request: String, answer: String) {
        #expect(call(request, answer) == nil)
    }

    @Test func typesOnlyWhereTheKeyboardIsInAField() {
        let elsewhere = ScreenView(elements: window.elements, cursor: "b1")
        for screen in [elsewhere, ScreenView(elements: window.elements)] {
            #expect(
                StepReader(screen).step(StepAnswer("type hello", probability: 1), for: "type hello", apps: []) == nil)
        }
    }

    @Test func knowsAFewKeys() {
        #expect(call("undo that", "key undo") == .press("cmd+z"))
        #expect(call("mach das rückgängig", "key undo") == .press("cmd+z"))
        #expect(call("select all", "key selectall") == .press("cmd+a"))
        #expect(call("open a new tab", "key newtab") == .press("cmd+t"))
        #expect(call("undo and send it", "key undo") == nil)
        #expect(call("save", "key save") == nil)
        #expect(call("press enter", "key enter") == nil)
        #expect(call("delete all", "key selectall") == nil)
        let mail = StepReader(ScreenView(frontApp: "com.apple.mail", elements: window.elements))
        #expect(
            mail.step(StepAnswer("key reload", probability: 1), for: "reload the page", apps: []) == nil)
    }

    @Test func scrollsOnlyInTheDirectionThatWasSaid() {
        #expect(call("scroll down a little", "scroll down 3") == .scroll(.down, at: nil))
        #expect(call("scroll down", "scroll up 3") == nil)
        #expect(call("scroll down to the invoice", "scroll down") == nil)
    }

    /// The decision model is outside this Mac. What stands in a field stays here unless the user said it.
    @Test func theDescriptionHoldsNothingOfAField() {
        let step = reader.step(
            StepAnswer("set 009 hello", probability: 1), for: "type hello into the subject", apps: [])
        #expect(step?.description == "type \"hello\" into the text field \"subject\", without sending it")
        let nameless = reader.step(StepAnswer("type hello", probability: 1), for: "type hello", apps: [])
        #expect(nameless?.description == "type \"hello\" into the text field, without sending it")
    }

    @Test(arguments: [
        ("Klick bitte mal auf das Suchfeld.", "click the Suchen field"),
        ("tippe Hallo ins Suchfeld", "type Hallo into the Suchen field"), ("Gib Hallo Welt ein", "type Hallo Welt"),
        ("mach das rückgängig", "undo that"), ("Doppelklick auf Robin", "double click Robin: Minutes from Tuesday"),
        ("geh zu den Entwürfen", "click Entwürfe"), ("click on the subject line, please", "click the Subject field"),
        ("klick auf das Ding", "click Ding"), ("tippe auf Senden", "click Send"),
        ("type hello in the morning", "type hello in the morning"), ("open Safari", "open Safari"),
        ("Tippe-Rechnung", "type Rechnung"),
    ])
    func asksInEnglish(request: String, question: String) {
        #expect(reader.question(for: request) == question)
    }

    @Test func aCommandCanBeTheNameOfAButton() {
        #expect(call("save this", "click 002") == click("b2"))
        #expect(call("save the world", "click 002") == nil)
        #expect(call("robin", "click 011") == nil)
    }

    @Test func aFieldCanBeCalledTo() {
        let draft = StepReader(
            ScreenView(elements: [
                element("t", "To", role: "AXTextField"), element("a", "An", role: "AXTextField"),
                element("m", "Message", role: "AXTextArea"),
            ]))
        func call(_ request: String, _ answer: String) -> ToolCall? {
            draft.step(StepAnswer(answer, probability: 1), for: request, apps: [])?.call
        }
        #expect(call("tap the to field please", "click 001") == .click(.element("t"), .single))
        #expect(call("klick auf das Feld An", "click 002") == .click(.element("a"), .single))
        #expect(call("go to the field", "click 001") == nil)
        #expect(call("go to the text field", "click 003") == nil)
    }
}
