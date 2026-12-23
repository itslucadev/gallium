/// A key with modifiers, read strictly. Anything unclear is no combo, so it is never pressed.
struct KeyCombo: Hashable, Sendable {
    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1)
        static let shift = Modifiers(rawValue: 2)
        static let option = Modifiers(rawValue: 4)
        static let control = Modifiers(rawValue: 8)
    }

    enum Named: String, Hashable, Sendable, CaseIterable {
        case `return`, tab, space, escape, delete, forwardDelete, up, down, left, right, home, end, pageUp, pageDown
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    }

    enum Key: Hashable, Sendable {
        case character(Character)
        case named(Named)
    }

    var modifiers: Modifiers
    var key: Key

    init(_ modifiers: Modifiers = [], _ key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    /// Reads for example `cmd+shift+n`, `return` or `cmd++`.
    init?(_ text: String) {
        var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map {
            String($0.filter { $0 != " " })
        }
        if text == " " { parts = ["space"] }
        if parts.count >= 2, parts.suffix(2) == ["", ""] { parts.replaceSubrange((parts.count - 2)..., with: ["+"]) }
        guard let last = parts.popLast() else { return nil }

        var modifiers: Modifiers = []
        for part in parts {
            guard let modifier = Self.modifierNames[part] else { return nil }
            modifiers.insert(modifier)
        }
        if let named = Self.keyNames[last] ?? Named.allCases.first(where: { $0.rawValue.lowercased() == last }) {
            self.init(modifiers, .named(named))
        } else if last.count == 1, let character = last.first, character.isASCII,
            character.isLetter || character.isNumber || character.isPunctuation || character.isSymbol
        {
            self.init(modifiers, .character(character))
        } else {
            return nil
        }
        // Control characters that are keys of their own.
        if modifiers == .control, case .character(let character) = key {
            switch character {
            case "m", "j": self = KeyCombo([], .named(.return))
            case "i": self = KeyCombo([], .named(.tab))
            case "h": self = KeyCombo([], .named(.delete))
            case "[": self = KeyCombo([], .named(.escape))
            default: break
            }
        }
    }

    /// As menus show it, for example ⇧⌘N.
    var symbols: String {
        var text = ""
        for (modifier, symbol) in [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        where modifiers.contains(modifier) { text += symbol }
        switch key {
        case .character(let character): return text + character.uppercased()
        case .named(let named): return text + (Self.keySymbols[named] ?? named.rawValue.uppercased())
        }
    }

    private static let modifierNames: [String: Modifiers] = [
        "cmd": .command, "command": .command, "⌘": .command, "meta": .command, "shift": .shift, "⇧": .shift,
        "opt": .option, "option": .option, "alt": .option, "⌥": .option, "ctrl": .control, "control": .control,
        "⌃": .control,
    ]
    private static let keyNames: [String: Named] = [
        "enter": .return, "esc": .escape, "backspace": .delete, "del": .forwardDelete, "arrowup": .up,
        "arrowdown": .down, "arrowleft": .left, "arrowright": .right,
    ]
    private static let keySymbols: [Named: String] = [
        .return: "↩", .tab: "⇥", .space: "␣", .escape: "⎋", .delete: "⌫", .forwardDelete: "⌦", .up: "↑", .down: "↓",
        .left: "←", .right: "→",
    ]
}
