import Core
import Foundation
import LocalModel

/// Turns the answer of the local model into an action, but only if this code can account for every word of the request:
/// each one is part of the command, says nothing, or belongs to the name of exactly one control. The model is wrong now
/// and then, and these rules do not take its word for anything. See docs/adr/0011-local-model.md.
struct StepReader: Sendable {
    private static let maxControls = 80

    /// By their number in the list, beginning with 1. Fields count also without a name.
    private let controls: [Control]
    /// As the local model reads them. Without what a field contains after its name, so that it stays the same while
    /// somebody writes. A field without a name may be called by its content, which only the local model gets to see.
    let list: [String]
    private let cursor: String?
    private let frontApp: String?

    private struct Control {
        let id: String
        let isField: Bool
        /// Does something, as opposed to a row or a link that shows something.
        let isCommand: Bool
        let name: String
        let words: [String]

        init(_ element: ScreenElement) {
            id = element.id
            isField = element.isField
            isCommand = !isField && !Words.showing.contains(element.role)
            name = isField ? element.label.components(separatedBy: ": ")[0] : element.label
            words = StepReader.words(name)
        }
    }

    init(_ screen: ScreenView) {
        let all = screen.elements.filter { $0.isControl || $0.isField }
        // Nothing the rules would have to know about is left out: with more, a name may fit twice.
        controls = all.count <= Self.maxControls ? all.map(Control.init) : []
        list = zip(all, controls).map { element, control in
            let kind = control.isField ? "field" : ["AXRow", "AXCell"].contains(element.role) ? "item" : "button"
            return "\(kind) \(control.name.isBlank ? "text" : control.name)"
        }
        cursor = screen.cursor
        frontApp = screen.frontApp
    }

    /// What one answer stands for, checked against the request.
    struct Step: Sendable, Equatable {
        let call: ToolCall
        /// For the decision model, in words that the user said or that it may know anyway.
        let description: String
        let isGerman: Bool
    }

    private struct Action {
        let call: ToolCall
        let description: String
    }

    func step(_ answer: StepAnswer, for request: String, apps: [InstalledApp]) -> Step? {
        let words = Self.words(request)
        let isGerman = !Words.german.isDisjoint(with: words)
        guard answer.probability >= 0.5, !request.contains(where: \.isNewline),
            Words.refusing.isDisjoint(with: words), !Words.correcting.contains(where: { Self.has($0, in: words) })
        else { return nil }
        let lines = answer.text.split(separator: "\n")
        let parts = lines.first?.split(separator: " ", maxSplits: 1).map(String.init) ?? []
        guard lines.count == 1, let action = parts.first else { return nil }
        let rest = parts.dropFirst().first ?? ""

        let found: Action?
        switch action {
        case "click": found = click(rest, .single, words, apps)
        case "double": found = click(rest, .double, words, apps)
        case "right": found = click(rest, .right, words, apps)
        case "type": found = type(rest, nil, request)
        case "set":
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            found = parts.count == 2 ? type(parts[1], control(parts[0]), request) : nil
        case "key": found = press(rest, words)
        case "scroll": found = scroll(rest, words)
        default: found = nil
        }
        return found.map { Step(call: $0.call, description: $0.description, isGerman: isGerman) }
    }

    private func control(_ number: String) -> Control? {
        guard let index = Int(number), controls.indices.contains(index - 1) else { return nil }
        return controls[index - 1]
    }

    // MARK: Clicking

    /// Whether the request is about a double click or a right click.
    static func wantsOtherClick(_ request: String) -> Bool {
        let words = words(request)
        if !["doppelklick", "doppelklicke", "rechtsklick", "rechtsklicke"].allSatisfy({ !words.contains($0) }) {
            return true
        }
        return zip(words, words.dropFirst()).contains { ["double", "right"].contains($0) && $1.hasPrefix("click") }
    }

    private func click(
        _ number: String, _ kind: ClickKind, _ words: [String], _ apps: [InstalledApp]
    ) -> Action? {
        guard let proposed = control(number) else { return nil }
        let (isDouble, isRight) = (
            !Words.double.isDisjoint(with: words), !Words.right.isDisjoint(with: words)
        )
        let asked: ClickKind? = isDouble && isRight ? nil : isDouble ? .double : isRight ? .right : .single
        let verbs = kind == .single ? Words.click : Words.click.union(Words.double).union(Words.right)
        guard asked == kind else { return nil }
        // "Snooze this" says no more than the name of the button.
        let isNameOnly = kind == .single && verbs.isDisjoint(with: words)
        guard isNameOnly || !verbs.isDisjoint(with: words),
            let target = target(words.filter { !verbs.contains($0) }, isNameOnly: isNameOnly),
            target.id == proposed.id
        else { return nil }
        // "Open Calendar" with a button of this name: nobody knows which one is meant.
        let said = words.filter { !verbs.contains($0) && !Words.fillers.contains($0) }
        if !Words.opening.isDisjoint(with: words),
            apps.contains(where: { $0.names.contains { [target.words, said].contains(Self.words($0)) } })
        {
            return nil
        }
        // "Press delete" means the key.
        if !Words.pressing.isDisjoint(with: words), said.count == 1, Words.keys.contains(said[0]) { return nil }
        let verb = [.single: "click", .double: "double-click", .right: "right-click"][kind] ?? "click"
        return Action(
            call: .click(.element(target.id), kind), description: "\(verb) \(description(of: target, for: words))")
    }

    /// The one control that these words name completely.
    private func target(_ words: [String], isNameOnly: Bool = false) -> Control? {
        var wantsField = false
        var wantsButton = false
        var named: [String] = []
        for word in words {
            if Words.field.contains(word) {
                wantsField = true
            } else if Words.button.contains(word) {
                wantsButton = true
            } else if let end = Words.fieldEnds.first(where: { word.hasSuffix($0) && word.count > $0.count + 1 }) {
                // "Suchfeld"
                wantsField = true
                named.append(String(word.dropLast(end.count)))
            } else {
                named.append(word)
            }
        }
        guard !(wantsField && wantsButton) else { return nil }
        let candidates = controls.filter { wantsField ? $0.isField : wantsButton ? !$0.isField : true }
        // A name may consist of words that otherwise say nothing, as in "To", "Next page" or "Text field".
        let exact = candidates.filter { !$0.words.isEmpty && $0.words == words || wantsField && isField($0, words) }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        named.removeAll { Words.fillers.contains($0) }
        guard !named.isEmpty else {
            // "Click into the text field" is clear if there is only one.
            return wantsField && candidates.count == 1 ? candidates[0] : nil
        }
        func meaning(_ control: Control) -> [String] { control.words.filter { !Words.fillers.contains($0) } }
        let same = candidates.filter { control in
            let name = meaning(control)
            return name.count == named.count && zip(name, named).allSatisfy { Self.isSame($0, $1) }
        }
        if !same.isEmpty { return same.count == 1 ? same[0] : nil }
        guard !isNameOnly else { return nil }
        let fitting = candidates.filter { control in
            named.allSatisfy { word in control.words.contains { Self.isSame($0, word) } }
        }
        // Part of a name is enough for a mail or a field, but "Reply" is not "Reply all" and "Save" not "Don't save".
        guard fitting.count == 1, !fitting[0].isCommand else { return nil }
        return fitting[0]
    }

    /// "The to field", "das Feld An": the name is right beside the word, since "go to the field" means another one.
    private func isField(_ control: Control, _ words: [String]) -> Bool {
        guard let name = control.words.first, control.words.count == 1, Words.fillers.contains(name),
            let place = words.firstIndex(where: Words.field.contains)
        else { return false }
        let rest = words.enumerated().filter { abs($0.offset - place) != 1 || $0.element != name }.map(\.element)
        return rest.count == words.count - 1
            && rest.allSatisfy { Words.field.contains($0) || Words.fillers.contains($0) }
    }

    /// The same word, or the same with a German ending: "Entwürfen" for "Entwürfe", "such" for "suchen".
    private static func isSame(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        let (short, long) = one.count < other.count ? (one, other) : (other, one)
        return short.count >= 4 && long.hasPrefix(short)
            && ["e", "n", "s", "en", "er", "es", "em"].contains(long.dropFirst(short.count))
    }

    /// A field may be called by what somebody wrote in it. Only what the user said themselves leaves the Mac.
    private func description(of control: Control, for words: [String]) -> String {
        guard control.isField else { return "the control \"\(control.name.prefix(120))\"" }
        let said = control.words.filter(words.contains)
        return said.isEmpty ? "the text field" : "the text field \"\(said.joined(separator: " "))\""
    }

    // MARK: Typing

    private func type(_ typed: String, _ proposed: Control?, _ request: String) -> Action? {
        var typed = typed.trimmingCharacters(in: .whitespaces)
        guard let place = request.range(of: typed, options: .caseInsensitive), !typed.isEmpty,
            isWhole(place, in: request)
        else { return nil }
        // As the user said it, without the full stop that belongs to the request. A question mark belongs to the text,
        // unless the request is the question.
        typed = String(request[place])
        let said = Self.words(String(request[..<place.lowerBound]))
        let after = Self.words(String(request[place.upperBound...]))
        if after.isEmpty {
            while let last = typed.last, ".!?".contains(last) { typed.removeLast() }
            if request[place.lowerBound...].contains("?"), Words.asking.isDisjoint(with: said) { typed += "?" }
        }

        let inside = Self.words(typed)
        guard let first = inside.first, !Words.into.contains(first), !Words.onto.contains(first),
            // "Type the date of tomorrow" describes the text.
            !Words.describing.contains(first),
            // "Type hello and press return" is more than one step.
            Words.connecting.isDisjoint(with: inside), Words.commands.isDisjoint(with: inside),
            !beginsAnotherStep(typed), !describesItself(inside)
        else { return nil }
        // "Type two for quantity": the name of a field at the end is hardly meant as text.
        for start in inside.indices.dropFirst() {
            let end = Array(inside[start...])
            guard target(end)?.isField != true, Words.field.isDisjoint(with: end) else { return nil }
        }

        // "Type please call me back": the word may belong to the text.
        guard let last = said.last(where: { !Words.betweenVerbAndText.contains($0) }), Words.type.contains(last) else {
            return nil
        }
        let before = said.filter { !Words.fillers.contains($0) }
        guard before.count == 1, let verb = before.first else { return nil }
        var end = after
        if end.last == "ein" { end.removeLast() } else if verb == "gib" { return nil }

        let target: Control?
        if end.isEmpty {
            target = controls.first { $0.id == cursor && $0.isField }
            guard proposed == nil || proposed?.id == target?.id else { return nil }
        } else {
            guard Words.into.contains(end.removeFirst()) else { return nil }
            target = self.target(end)
            // The model may leave out the field, but it must not name another one.
            guard proposed == nil || proposed?.id == target?.id else { return nil }
        }
        guard let target, target.isField else { return nil }
        return Action(
            call: .type(typed, into: .element(target.id)),
            description: "type \"\(typed)\" into \(description(of: target, for: end)), without sending it")
    }

    /// "Hello, save it", but not "save the date".
    private func beginsAnotherStep(_ typed: String) -> Bool {
        let clauses = typed.split { ",.;:!?".contains($0) }.map { Self.words(String($0)) }
        if clauses.dropFirst().contains(where: { $0.first.map(Words.steps.contains) == true }) { return true }
        let words = clauses.flatMap(\.self)
        return zip(words, words.dropFirst()).contains { Words.steps.contains($0) && Words.pointing.contains($1) }
    }

    /// "Hello in French", "today's date": how the text should be, not the text.
    private func describesItself(_ words: [String]) -> Bool {
        if words.dropFirst().first == "s" || !Words.manner.isDisjoint(with: words) { return true }
        return zip(words, words.dropFirst()).contains {
            Words.beforeManner.contains($0) && Words.mannerAfterPlace.contains($1)
        }
    }

    private func isWhole(_ place: Range<String.Index>, in text: String) -> Bool {
        func isInWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        return !isInWord(text[..<place.lowerBound].last) && !isInWord(text[place.upperBound...].first)
    }

    // MARK: Keys and scrolling

    private struct Shortcut {
        let keys: String
        let description: String
        /// One word of each group has to be there.
        let needed: [Set<String>]
        var optional: Set<String> = []
        var isForBrowsers = false
    }

    private static let shortcuts = [
        "undo": Shortcut(
            keys: "cmd+z", description: "undo the last change",
            needed: [["undo", "rückgängig", "widerrufe", "widerrufen"]],
            optional: ["mach", "mache", "machen", "step", "schritt", "last", "letzten", "letzte", "change", "änderung"]),
        "redo": Shortcut(
            keys: "cmd+shift+z", description: "redo the last undone change",
            needed: [["redo", "wiederherstellen"]]),
        "selectall": Shortcut(
            keys: "cmd+a", description: "select everything",
            needed: [
                ["select", "markiere", "markier", "markieren", "wähle", "wähl"], ["all", "everything", "alles"],
            ],
            optional: ["aus"]),
        "newtab": Shortcut(
            keys: "cmd+t", description: "open a new empty tab in the browser",
            needed: [["new", "neuen", "neuer"], ["tab"]],
            optional: ["open", "öffne", "öffnen", "mach", "mache", "auf"], isForBrowsers: true),
        "reload": Shortcut(
            keys: "cmd+r", description: "reload the page",
            needed: [["reload", "refresh", "neu"]], optional: ["page", "seite", "tab", "lade", "laden"],
            isForBrowsers: true),
    ]

    private func press(_ name: String, _ words: [String]) -> Action? {
        guard let shortcut = Self.shortcuts[name.filter(\.isLetter)],
            shortcut.needed.allSatisfy({ !$0.isDisjoint(with: words) }),
            !shortcut.isForBrowsers || frontApp.map(Self.isBrowser) == true
        else { return nil }
        let known = shortcut.needed.reduce(shortcut.optional.union(Words.fillers)) { $0.union($1) }
        return known.isSuperset(of: words)
            ? Action(call: .press(shortcut.keys), description: shortcut.description) : nil
    }

    private func scroll(_ rest: String, _ words: [String]) -> Action? {
        let directions: [(String, ScrollDirection, Set<String>)] = [
            ("down", .down, ["down", "runter", "unten", "herunter"]), ("up", .up, ["up", "hoch", "oben", "rauf"]),
        ]
        guard let (name, direction, said) = directions.first(where: { rest.hasPrefix($0.0) }),
            !said.isDisjoint(with: words), !Words.scroll.isDisjoint(with: words),
            Words.fillers.union(Words.scroll).union(Words.scrollExtras).union(said).isSuperset(of: words)
        else { return nil }
        return Action(call: .scroll(direction, at: nil), description: "scroll \(name)")
    }

    static func isBrowser(_ app: String) -> Bool { Words.browsers.contains(app) }

    /// Lower case, without punctuation.
    fileprivate static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func has(_ phrase: [String], in words: [String]) -> Bool {
        words.indices.contains { words[$0...].starts(with: phrase) }
    }
}

extension StepReader {
    /// The request in the words that the model knows: English commands and the names as they are in the list.
    func question(for request: String) -> String {
        var text = request.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        text = text.replacing(/(?i)\b(please|bitte|mal|eben|kurz)\b ?/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            // As recognition sometimes writes "Tippe Rechnung".
            .replacing(/(?i)^(type|tippe?|gib|klicke?)-/) { "\($0.1) " }
        if let match = text.wholeMatch(of: /(?i)(?:mach )?(?:einen? )?(?:doppelklicke?|double[- ]click) (.+)/) {
            return "double click " + name(match.1)
        }
        if let match = text.wholeMatch(of: /(?i)(?:mach )?(?:einen? )?(?:rechtsklicke?|right[- ]click) (.+)/) {
            return "right click " + name(match.1)
        }
        if let match = text.wholeMatch(of: /(?i)(?:klicke?|drücke?|tippe? auf|tippe? in|gehe?|click|tap|go) (.+)/) {
            return "click " + name(match.1)
        }
        if let match = text.wholeMatch(of: /(?i)(?:type|tippe?|gib) (.+) (?:into|ins|in|im) (.+?)(?: ein)?/),
            target(Self.words(String(match.2))) != nil
        {
            return "type \(match.1) into " + name(match.2)
        }
        if let match = text.wholeMatch(of: /(?i)(?:tippe?|gib) (.+?)(?: ein)?/) { return "type \(match.1)" }
        if text.firstMatch(of: /(?i)\brückgängig\b|^widerrufen?\b/) != nil { return "undo that" }
        if text.wholeMatch(of: /(?i)(?:markiere?|wähle?) alles(?: aus)?/) != nil { return "select all" }
        if text.firstMatch(of: /(?i)\bneuen tab\b/) != nil { return "open a new tab" }
        if text.wholeMatch(of: /(?i)lade (?:die )?(?:seite )?neu/) != nil { return "reload the page" }
        return text
    }

    /// The name of the control that is meant. The words of the user if that is not clear.
    private func name(_ part: Substring) -> String {
        guard let target = target(Self.words(String(part))) else {
            let place = #/(?i)(?:auf|into|in|ins|on|onto|zu|zum|zur|to) /#
            let rest = part.prefixMatch(of: place).map { part[$0.range.upperBound...] } ?? part
            return rest.trimmingCharacters(in: .whitespaces).replacing(#/(?i)^(?:das|den|die|der|dem) /#, with: "")
        }
        let name = target.name.isBlank ? "text" : target.name
        return target.isField ? "the \(name) field" : name
    }
}

extension ScreenElement {
    /// Where text can be typed.
    var isField: Bool { !isSecure && holdsText }

    /// Its label can contain what the user wrote.
    var holdsText: Bool { ["AXComboBox", "AXSearchField", "AXTextArea", "AXTextField"].contains(role) }
}

/// Every word that the rules for the local model know.
private enum Words {
    static let click: Set = [
        "click", "press", "push", "hit", "tap", "select", "choose", "klick", "klicke", "klicken", "drück", "drücke",
        "drücken", "tipp", "tippe", "wähl", "wähle", "open", "öffne", "go", "geh", "gehe",
    ]
    static let pressing: Set = ["press", "push", "hit", "drück", "drücke", "drücken"]
    static let keys: Set = [
        "delete", "backspace", "enter", "return", "escape", "esc", "tab", "space", "shift", "control", "option",
        "command", "home", "end", "up", "down", "left", "right", "löschen", "entfernen", "eingabe", "leertaste",
        "umschalt", "steuerung",
    ]
    /// Roles whose name tells what they show and not what they do.
    static let showing: Set = ["AXRow", "AXCell", "AXLink"]
    static let opening: Set = ["open", "öffne", "go", "geh", "gehe"]
    static let double: Set = ["double", "doppelklick", "doppelklicke", "doppelt"]
    static let right: Set = ["right", "rechtsklick", "rechtsklicke", "rechts"]
    static let type: Set = ["type", "tipp", "tippe", "gib"]
    static let scroll: Set = ["scroll", "scrolle", "scrollen"]
    static let scrollExtras: Set = [
        "bit", "little", "bisschen", "etwas", "stück", "further", "more", "weiter", "nach", "page", "seite",
    ]
    static let field: Set = [
        "field", "box", "line", "textbox", "feld", "zeile", "textfeld", "eingabefeld", "textfield",
    ]
    static let fieldEnds = ["feldes", "feld"]
    static let button: Set = ["button", "knopf", "schaltfläche", "taste"]
    static let into: Set = ["into", "in", "ins", "im"]
    static let onto: Set = ["on", "onto", "to", "auf", "an"]
    static let describing: Set = [
        "the", "a", "an", "my", "this", "that", "der", "die", "das", "den", "ein", "eine", "einen", "mein", "meine",
        "meinen", "it", "es", "something", "some", "anything", "etwas", "irgendwas", "irgendetwas", "was", "what",
        "up", "out", "down", "me", "us", "him", "her", "them", "his", "their", "our", "your", "mir", "uns", "ihm",
        "ihr",
        "ihnen", "sein", "seine", "ihre", "unser", "unsere", "dein", "deine", "einem", "einer", "current", "aktuelle",
        "aktuelles", "heutige", "heutiges", "morgige", "morgiges",
    ]
    /// Only these stand between the verb and the text without a doubt.
    static let betweenVerbAndText: Set = ["mal", "eben", "kurz", "just"]
    static let asking: Set = ["can", "could", "would", "will", "kannst", "könntest", "würdest"]
    static let manner: Set = [
        "uppercase", "lowercase", "capitals", "großbuchstaben", "kleinbuchstaben", "großgeschrieben",
        "kleingeschrieben", "twice", "zweimal", "dreimal",
    ]
    static let beforeManner: Set = ["in", "auf", "as", "als", "all"]
    static let mannerAfterPlace: Set = [
        "english", "german", "french", "spanish", "italian", "turkish", "polish", "russian", "chinese", "japanese",
        "englisch", "deutsch", "französisch", "spanisch", "italienisch", "türkisch", "polnisch", "russisch",
        "chinesisch", "japanisch", "capital", "caps", "small", "block", "bold", "italic", "italics", "quotes", "fett",
        "kursiv", "anführungszeichen",
    ]
    static let connecting: Set = ["and", "then", "or", "und", "dann", "oder"]
    /// Say nothing about what is to be done.
    static let fillers: Set = [
        "please", "bitte", "mal", "eben", "kurz", "just", "now", "jetzt", "ok", "okay", "hey", "gallium", "so", "also",
        "can", "could", "you", "kannst", "könntest", "du", "the", "a", "an", "this", "that", "it", "here", "der", "die",
        "das", "den", "dem", "ein", "eine", "einen", "hier", "on", "onto", "to", "into", "in", "ins", "im", "auf", "zu",
        "zum", "zur", "text", "for", "me", "mir",
    ]
    /// Take something back, set a condition or a time, or leave something out.
    static let refusing: Set = [
        "not", "don", "dont", "never", "no", "nope", "stop", "wait", "cancel", "except", "without", "instead",
        "actually", "if", "when", "unless", "until", "after", "before", "nicht", "nein", "nie", "kein", "keine",
        "keinen", "stopp", "halt", "warte", "außer", "ohne", "statt", "stattdessen", "sondern", "wenn", "falls",
        "sobald", "bis", "nachdem", "bevor", "doch",
    ]
    /// Take back what was just said, in more than one word.
    static let correcting = [
        ["i", "mean"], ["i", "meant"], ["ich", "meine"], ["ich", "meinte"], ["make", "that"], ["scratch", "that"],
        ["besser", "gesagt"],
    ]
    /// Begin another step if they start a clause or point at something.
    static let steps: Set = [
        "save", "close", "open", "copy", "paste", "post", "undo", "scroll", "print", "speicher", "speichere",
        "speichern", "schließ", "schließe", "öffne", "kopier", "kopiere", "poste", "druck", "drucke",
    ]
    static let pointing: Set = ["it", "this", "that", "es", "das", "ihn", "sie"]
    /// Begin another step within what looks like text to type.
    static let commands: Set = [
        "click", "press", "hit", "send", "submit", "delete", "enter", "return", "klick", "klicke", "drück", "drücke",
        "schick", "schicke", "sende", "abschicken", "absenden", "lösch", "lösche", "eingabetaste", "search", "suche",
    ]
    static let german: Set = [
        "klick", "klicke", "klicken", "drück", "drücke", "drücken", "tipp", "tippe", "wähl", "wähle", "öffne", "geh",
        "gehe", "gib", "doppelklick", "doppelklicke", "rechtsklick", "rechtsklicke", "scrolle", "mach", "mache",
        "markier", "markiere", "lade", "rückgängig", "bitte", "das", "den", "dem", "die", "auf", "ins", "nach",
        "neuen", "neu", "alles", "runter", "hoch", "kannst",
    ]
    /// Keys such as Command-R mean something else elsewhere.
    static let browsers: Set = [
        "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "app.zen-browser.zen",
    ]
}
