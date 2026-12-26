import Core

/// The words that make a control risky, in English and German, with the most common ones of other languages.
/// Too many matches only cost a question; a missing one costs a mistake.
enum RiskWords {
    /// The most serious kind named in the text.
    static func kind(in text: String) -> Confirmation.Kind? {
        if namesPlace(text) { return nil }
        for (kind, symbols) in symbols where text.contains(where: symbols.contains) { return kind }
        let readings = FoldedText.readings(of: text)
        return lists.first { list in readings.contains(where: list.matches) }?.kind
    }

    /// Only where something is found: "My orders", "Comments". Going there does nothing.
    private static func namesPlace(_ text: String) -> Bool {
        let words = text.split(separator: " ").map { FoldedText.fold(String($0)) }.filter { !owners.contains($0) }
        return !words.isEmpty && words.allSatisfy(places.contains)
    }
    private static let owners: Set<String> = ["my", "your", "meine", "deine", "ihre", "alle", "all"]
    private static let places: Set<String> = [
        "orders", "bestellungen", "einkaufswagen", "warenkorb", "reservierungen", "buchungen", "abonnements", "abos",
        "comments", "kommentare", "posts", "einladungen", "zahlungen", "payments", "verkaufe", "einkaufe",
    ]

    /// Search fields that do not say so by their role.
    static func namesSearch(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains {
            ["search", "suche", "suchen", "durchsuchen"].contains($0.words.first)
        }
    }

    static func acceptsCookies(_ text: String) -> Bool {
        // "Accept" alone may agree to anything.
        let all: Set<String> = ["all", "alle", "alles", "cookies"]
        let fillers: Set<String> = ["und", "and", "close", "schliessen", "optional"]
        let consent: Set<String> = ["accept", "akzeptieren", "zustimmen", "annehmen"]
        return FoldedText.readings(of: text).contains { reading in
            !consent.isDisjoint(with: reading.words) && !all.isDisjoint(with: reading.words)
                && reading.words.allSatisfy(all.union(fillers).union(consent).contains)
        }
    }

    /// "Yes, delete my account" is no headline.
    static func concernsTheUser(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            reading.words.contains {
                [
                    "my", "mein", "meine", "meinen", "meinem", "meiner", "account", "konto", "yes", "ja", "please",
                    "bitte", "i",
                ].contains($0)
            }
        }
    }

    /// A page that asks to be let in somewhere: "App X wants to access your mails".
    static func asksForAccess(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            reading.words.contains {
                ["access", "permission", "permissions", "zugriff", "berechtigung", "berechtigungen"].contains($0)
            }
        }
    }

    /// Whether going on agrees to terms: "By continuing, you agree to our Terms of Service". Only naming terms is not
    /// enough, and neither is a rule for everyone who uses the site, which stands at the foot of all its pages.
    static func agreesToTerms(_ text: String) -> Bool {
        // Every sentence for itself, or a harmless one would hide the next. "Example.com" is no end of a sentence.
        let sentences = text.split(separator: /[.!?;:]\s+(?=\p{Lu})|\n+/).map(String.init)
        var whole = ""
        return sentences.contains { sentence in
            // "You agree to the Acme Inc. Terms" and "to Yahoo! Terms" are one sentence.
            whole = whole.utf8.count < 1000 && isCutOff(whole, before: sentence) ? whole + " " + sentence : sentence
            return [sentence, whole].contains { FoldedText.readings(of: $0).contains { agreesToTerms($0.words) } }
        }
    }

    private static func isCutOff(_ start: String, before rest: String) -> Bool {
        FoldedText.readings(of: start).contains { reading in
            let words = reading.words
            if words.last.map(abbreviations.contains) == true { return true }
            return !reader.isDisjoint(with: words) && !words.contains { $0.hasPrefix("cookie") }
                && FoldedText.readings(of: rest).contains { $0.words.prefix(2).contains(where: namesTerms) }
        }
    }

    private static func namesTerms(_ word: String) -> Bool {
        terms.contains(word) || policies.contains(word)
            || (termsStems + ["privacy", "datenschutz", "richtlinie"]).contains(where: word.contains)
    }

    private static let abbreviations: Set<String> = ["inc", "ltd", "co", "corp", "llc", "plc", "gmbh"]

    private static func agreesToTerms(_ words: [String]) -> Bool {
        let verb = words.indices.first { index in
            (agreement.contains(words[index]) || agreementStems.contains(where: words[index].contains))
                && !(index > 0 && ["we", "wir"].contains(words[index - 1]))
        }
        guard let verb, !isAboutSiteUse(words, verb: verb) else { return false }
        if words.contains(where: { terms.contains($0) || termsStems.contains(where: $0.contains) }) { return true }
        // Cookies have banners of their own, but not what is agreed to besides them.
        let isPrivacy = words.contains { word in ["privacy", "datenschutz"].contains(where: word.contains) }
        let isPolicy = words.indices.contains { index in
            (policies.contains(words[index]) || words[index].contains("richtlinie"))
                && !words[index].hasPrefix("cookie") && !(index > 0 && words[index - 1].hasPrefix("cookie"))
        }
        if isPrivacy || isPolicy { return true }
        if words.contains(where: { $0.hasPrefix("cookie") }) { return false }
        // What is agreed to is often a link, and so a text of its own: "By continuing, you agree to our".
        return !reader.isDisjoint(with: words) && words.last.map(leadIns.contains) == true
    }

    /// "By using this site, you agree": no button changes anything about that. A click named beside it does.
    private static func isAboutSiteUse(_ words: [String], verb: Int) -> Bool {
        let isUse = words.indices.contains { index in
            guard siteUse.contains(words[index]) else { return false }
            // "To use this service, you must agree" asks for it now.
            if index < verb, words[..<index].contains(where: conditions.contains) { return true }
            return index > 0 && words[index - 1] == "by" || words.dropFirst(index + 1).first == "of" && index < verb
        }
        let isStep = words.indices.contains { index in
            guard steps.contains(words[index]) || stepStems.contains(where: words[index].contains) else { return false }
            // "By continuing to browse".
            return !(words[index] == "continuing" && words.dropFirst(index + 1).first == "to")
        }
        return isUse && !isStep
    }

    private static let conditions: Set<String> = ["by", "if", "when", "durch", "mit", "indem", "wenn"]
    private static let steps: Set<String> = [
        "continuing", "clicking", "click", "tapping", "tap", "pressing", "selecting", "proceeding", "signing",
        "registering", "creating", "joining", "submitting", "checking",
    ]
    private static let stepStems = ["klick", "fortfahr", "registrier", "absend", "antipp"]
    private static let agreement: Set<String> = [
        "agree", "agreeing", "accept", "accepting", "consent", "consenting", "acknowledge", "stimme", "stimmst",
        "stimmen", "einverstanden",
    ]
    private static let agreementStems = ["zustimm", "akzeptier"]
    private static let siteUse: Set<String> = [
        "use", "using", "browse", "browsing", "visit", "visiting", "access", "accessing", "nutzung", "nutzen", "nutzt",
        "verwendung", "verwenden", "besuch", "besuchen", "surfen",
    ]
    private static let terms: Set<String> = [
        "terms", "conditions", "tos", "eula", "contract", "agreement", "license", "licence", "agb", "agbs",
    ]
    private static let termsStems = ["bedingung", "vertrag", "lizenz", "vereinbarung"]
    private static let policies: Set<String> = ["policy", "policies"]
    private static let reader: Set<String> = ["you", "i", "ich", "du", "sie", "please", "bitte"]
    private static let leadIns: Set<String> = [
        "to", "the", "our", "its", "their", "these", "following", "mit", "den", "der", "die", "unsere", "unseren",
        "unserer", "folgenden",
    ]

    /// Pages of the system settings where every change is easily seen and set back.
    static func isHarmlessPane(_ title: String) -> Bool {
        [
            "appearance", "erscheinungsbild", "sound", "ton", "displays", "display", "monitore", "monitor", "wallpaper",
            "hintergrundbild", "desktop & dock", "schreibtisch & dock", "screen saver", "bildschirmschoner", "keyboard",
            "tastatur", "mouse", "maus", "trackpad", "notifications", "mitteilungen", "focus", "fokus", "battery",
            "batterie", "control center", "kontrollzentrum", "menu bar", "menuleiste", "wi-fi", "wlan", "bluetooth",
            "language & region", "sprache & region", "date & time", "datum & uhrzeit", "printers & scanners",
            "drucker & scanner", "game center", "game controllers", "gamecontroller",
        ].contains(FoldedText.fold(FoldedText.visible(title)))
    }

    /// Settings that protect the Mac, its accounts and the user's data.
    static func namesProtection(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains(where: protection.matches)
    }

    /// Like `kind`, but without a plain "Close" or, in the app of this name, "Quit Safari".
    static func kindBeyondClosing(in text: String, app: String?) -> Confirmation.Kind? {
        kind(in: text).flatMap { $0 == .close && onlyCloses(text, app: app) ? nil : $0 }
    }

    /// Closes a window, tab or dialog, or quits the app, and says nothing else. Everything unknown counts as more:
    /// "Close account", "Force Quit", "Quit course". Without an app, as on a web page, there is nothing to quit.
    static func onlyCloses(_ text: String, app: String?) -> Bool {
        guard kind(in: text) == .close else { return false }
        if ["✕", "✖", "✖️", "×"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return true }
        return FoldedText.readings(of: text).contains { reading in
            var words = reading.words
            if words.first == "quit" || words.last == "beenden" {
                guard let app else { return false }
                if words.first == "quit" { words.removeFirst() } else { words.removeLast() }
                return words.isEmpty || FoldedText.readings(of: app).contains { $0.words == words }
            }
            return words.contains(where: ["close", "schliessen"].contains) && words.allSatisfy(closing.contains)
        }
    }

    private static let closing: Set<String> = [
        "close", "schliessen", "window", "fenster", "tab", "button", "dialog", "the", "this", "das", "den", "dieses",
        "diesen",
    ]

    /// Words for buying and paying, or a currency. Pages often split a price, so the number may be elsewhere.
    static func namesMoney(_ text: String) -> Bool {
        [.buy, .pay].contains(kind(in: text)) || namesCurrency(text)
    }

    /// Nothing but a price, as on the buttons of stores: "9,99 €", "$4.99/month".
    static func isPrice(_ text: String) -> Bool {
        let number = "[0-9][0-9.,']*(?:,-)?"
        let currency = "(?:[€$£¥]|EUR|USD|GBP|CHF|JPY|Euro)"
        let time = "(?:\\s*(?:/|per|pro)\\s*\\p{L}+)?"
        let price = "^\\s*(?:\(currency)\\s*\(number)|\(number)\\s*\(currency))\(time)\\s*$"
        return text.range(of: price, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func namesCurrency(_ text: String) -> Bool {
        text.contains(/[€$£¥]|\b(?:EUR|USD|GBP|CHF|JPY|Euro)\b/.ignoresCase())
    }

    /// Words that agree to something named elsewhere, such as "OK" below "Delete this file?".
    static func isGenericConsent(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            reading.words.count <= 4 && reading.words.contains(where: consent.contains)
        }
    }

    /// Buttons that open an account, which often agrees to terms. Signing in to an account does not count.
    static func signsUp(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            let words = reading.words
            guard words.count <= 5 else { return false }
            return words.contains(where: ["signup", "register", "registrieren"].contains)
                || zip(words, words.dropFirst()).contains { $0 == "sign" && $1 == "up" }
                || words.contains("account") && words.contains("create")
                || words.contains("konto") && words.contains(where: ["erstellen", "anlegen", "eroffnen"].contains)
                || words.first == "join" && words.count <= 2
        }
    }

    /// Fields that hold a secret, also while "show password" makes the text visible.
    static func namesSecret(_ text: String) -> Bool { FoldedText.readings(of: text).contains(where: secret.matches) }

    static func namesPaymentData(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains(where: paymentData.matches)
    }

    /// Apps and panels that run commands.
    static func namesCommandLine(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains(where: commandLine.matches)
    }

    /// Buttons of editors that start the user's code.
    static func startsProgram(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            reading.words.contains {
                [
                    "run", "rerun", "debug", "debugging", "build", "execute", "task", "tasks", "ausfuhren",
                    "ausfuehren", "debuggen", "starten", "play",
                ].contains($0)
            }
        }
    }

    /// Opens whatever is selected.
    static func isOpen(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { ["open", "offnen", "oeffnen"].contains($0.words.first) }
    }

    /// Opens a draft in a mail app, which still has to be sent.
    static func startsReply(_ text: String) -> Bool {
        ["reply", "reply all", "forward", "antworten", "allen antworten", "an alle antworten", "weiterleiten"]
            .contains(FoldedText.fold(FoldedText.visible(text)))
    }

    static func isPaste(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains {
            ["paste", "einfugen", "einfuegen", "einsetzen"].contains($0.words.first)
        }
    }

    static func isPasteAndGo(_ text: String) -> Bool {
        isPaste(text)
            && FoldedText.readings(of: text).contains { reading in
                reading.words.dropFirst().contains {
                    ["go", "search", "open", "offnen", "oeffnen", "suchen", "suche", "aufrufen"].contains($0)
                }
            }
    }

    /// The field of a browser that opens addresses.
    static func namesAddressField(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains {
            !Set($0.words).isDisjoint(with: ["address", "adresse", "adress", "url", "location"])
                || $0.words.starts(with: ["smart", "search"])
                || $0.words.starts(with: ["intelligentes", "suchfeld"])
        }
    }

    /// Buttons that give a file its name.
    static func isSave(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains {
            ["save", "sichern", "speichern", "rename", "umbenennen", "export", "exportieren"].contains($0.words.first)
        }
    }

    static func isCancel(_ text: String) -> Bool {
        ["cancel", "abbrechen"].contains(FoldedText.fold(FoldedText.visible(text)))
    }

    static func isSend(_ text: String) -> Bool {
        FoldedText.readings(of: text).contains { reading in
            reading.words.count <= 3
                && reading.words.contains { ["send", "senden", "absenden", "abschicken"].contains($0) }
        }
    }

    /// Menus whose items hand something to another app.
    static func startsOtherApps(_ menu: String) -> Bool {
        FoldedText.readings(of: menu).contains { reading in
            let words = Set(reading.words)
            return [
                ["open", "with"], ["offnen", "mit"], ["oeffnen", "mit"], ["recent", "items"], ["benutzte", "objekte"],
                ["services"], ["dienste"], ["quick", "actions"], ["schnellaktionen"],
            ].contains(where: words.isSuperset)
        }
    }

    private struct List {
        let kind: Confirmation.Kind
        /// Whole words.
        let words: Set<String>
        /// Parts of words, since German joins them.
        let stems: [String]
        let phrases: [[String]]

        init(_ kind: Confirmation.Kind, words: String, stems: String = "", phrases: [String] = []) {
            self.kind = kind
            self.words = Set(words.split(separator: " ").map(String.init))
            self.stems = stems.split(separator: " ").map(String.init)
            self.phrases = phrases.map { $0.split(separator: " ").map(String.init) }
        }

        func matches(_ text: FoldedText) -> Bool {
            if text.words.contains(where: { word in words.contains(word) || stems.contains(where: word.contains) }) {
                return true
            }
            if text.words.count <= 4, words.contains(text.joined) || stems.contains(where: text.joined.contains) {
                return true
            }
            if text.spelled.contains(where: { spelled in words.contains { $0.count > 2 && spelled.contains($0) } }) {
                return true
            }
            return phrases.contains { phrase in
                text.words.indices.contains { text.words[$0...].starts(with: phrase) }
            }
        }
    }

    /// Most serious first.
    private static let lists = [
        List(
            .pay,
            words: "pay pays paying donate donation transfer wire withdraw deposit invest trade charge refund paypal "
                + "zahlen zahle spende payer pagar pagare betalen zaplac",
            stems: "payment bezahl zahlung uberweis ueberweis spenden abheb einzahl auszahl",
            phrases: ["send money", "geld senden", "apple pay", "google pay"]),
        List(
            .buy,
            words:
                "buy order orders purchase subscribe book reserve rent bid upgrade renew buchen buchung kasse bieten "
                + "mieten abo acheter comprar comprare kopen kup commander",
            stems: "purchas checkout preorder bestell kauf abonnier reservier ersteiger",
            phrases: ["check out", "place order", "start trial", "probeabo starten"]),
        List(
            .delete,
            words:
                "del erase erases trash discard revert destroy wipe purge clear reset overwrite replace revoke shred empty "
                + "deactivate leeren ersetzen supprimer effacer eliminar borrar elimina eliminare verwijderen usun",
            stems: "delet remov uninstall loesch losch entfern verwerf papierkorb zurucksetz zuruecksetz deinstallier "
                + "vernicht uberschreib ueberschreib",
            phrases: ["empty trash"]),
        List(
            .send,
            words: "send sends sending resend submit post publish reply tweet share comment dispatch broadcast invite "
                + "senden sende posten schicken antworten teilen kommentieren freigeben einladen envoyer enviar inviare "
                + "invia verzenden wyslij",
            stems: "absend abschick verschick versend veroffentlich veroeffentlich ubermittel uebermittel einreich "
                + "weiterleit",
            phrases: ["go live"]),
        List(
            .close,
            words: "close quit exit logout signout logoff shutdown restart reboot terminate kill leave eject verlassen "
                + "auswerfen fermer cerrar chiudi sluiten",
            stems: "schliess beenden abmeld ausschalt herunterfahr neustart auflegen",
            phrases: [
                "log out", "sign out", "log off", "shut down", "dont save", "nicht sichern", "nicht speichern",
                "neu starten", "end call", "end meeting", "hang up",
            ]),
        List(
            .other,
            words: "confirm approve authorize authorise accept agree allow grant install deploy merge unsubscribe "
                + "trust vertrauen vertraue annehmen erlauben zulassen signieren unterschreiben freischalten",
            stems: "bestatig bestaetig genehmig autorisier akzeptier zustimm installier kundig kuendig unterzeichn",
            phrases: [
                "cancel subscription", "cancel membership", "cancel plan", "cancel booking", "cancel account",
                "einverstanden",
            ]),
    ]

    private static let symbols: [(Confirmation.Kind, Set<Character>)] = [
        (.pay, ["💳", "💸", "💰", "💶", "💵"]), (.buy, ["🛒", "🛍", "🛍️"]), (.delete, ["🗑", "🗑️", "❌", "⌫"]),
        (.send, ["📤", "✉️", "✉", "📨", "➤", "📩"]), (.close, ["⏏", "⏏️", "⏻", "✕", "✖", "✖️", "×"]),
    ]

    private static let consent: Set<String> = [
        "ok", "okay", "yes", "ja", "continue", "weiter", "fortfahren", "proceed", "next", "done", "fertig", "go", "los",
        "apply", "anwenden", "ubernehmen", "uebernehmen", "finish", "abschicken", "sure", "sicher", "save", "sichern",
        "speichern", "start", "starten", "run", "ausfuhren", "ausfuehren", "enter",
    ]

    private static let secret = List(
        .other, words: "pin puk tan otp totp passwd pwd passkey",
        stems: "password passwort kennwort passcode passphrase geheimzahl einmalcode sicherheitscode "
            + "verifizierungscode bestatigungscode bestaetigungscode einmalpasswort wiederherstellungsschlussel",
        phrases: [
            "security code", "verification code", "one time code", "recovery key", "recovery code", "secret key",
            "private key", "seed phrase", "recovery phrase", "api key", "authentication code",
        ])

    private static let protection = List(
        .other,
        words: "firewall filevault gatekeeper privacy security sharing vpn proxy users groups administrator admin "
            + "account accounts accessibility extensions extension profiles login lock wallet touch dns mdm",
        stems: "datenschutz sicherheit freigabe benutzer accounts bedienungshilf erweiterung anmeld sperr passwort "
            + "password kennwort verschlussel encrypt backup",
        phrases: ["apple id", "icloud", "time machine", "remote login", "software update", "automatic updates"])

    private static let paymentData = List(
        .pay, words: "cvc cvv iban bic", stems: "kreditkart kartennummer creditcard cardnumber kontonummer",
        phrases: ["card number", "credit card", "debit card", "account number"])

    private static let commandLine = List(
        .other,
        words: "terminal iterm iterm2 xterm konsole console shell zsh bash powershell warp ghostty automator repl "
            + "spotlight launchpad",
        stems: "terminalapp eingabeaufforderung skripteditor scripteditor kurzbefehl entwicklertools devtools",
        phrases: [
            "script editor", "command prompt", "command line", "run script", "developer tools",
            "web inspector", "inspect element", "element untersuchen", "command palette", "befehlspalette",
            "name of a command", "namen eines befehls", "all commands",
            "alle befehle",
        ])
}
