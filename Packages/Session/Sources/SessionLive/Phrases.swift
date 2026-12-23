import AppKit
import Core
import Foundation
import NaturalLanguage

/// What Gallium says without a model, in the language of the request and not of the interface.
struct Phrases: Sendable {
    /// The name of an app as the user knows it.
    var appName: @Sendable (String) -> String = Phrases.installedName

    func did(_ call: ToolCall, on screen: ScreenView?, in language: Locale.Language) -> String {
        switch call {
        case .openApp(let app): text("did.openApp", in: language, appName(app))
        case .openURL(let url): text("did.openURL", in: language, url.host() ?? url.absoluteString)
        case .click(let target, _):
            screen?.label(of: target).map { text("did.click", in: language, $0.singleLine.limited(80)) }
                ?? text("did.clickUnnamed", in: language)
        case .scroll: text("did.scroll", in: language)
        case .type: text("did.type", in: language)
        case .press(let keys): text("did.press", in: language, keys)
        case .look, .ask: text("did.other", in: language)
        }
    }

    func question(for confirmation: Confirmation, in language: Locale.Language) -> String {
        text("confirm.\(confirmation.kind.rawValue)", in: language, confirmation.target.singleLine)
    }

    func text(_ key: String, in language: Locale.Language, _ arguments: String...) -> String {
        let code = language.languageCode == .german ? "de" : "en"
        let bundle = Bundle.module.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .module
        return String(format: bundle.localizedString(forKey: key, value: nil, table: nil), arguments: arguments)
    }

    /// Few words fit many languages, so short text is taken for English or German or for what was spoken before.
    static func language(of text: String, otherwise previous: Locale.Language) -> Locale.Language {
        let words = text.split(separator: " ").count
        // A single word is often a name.
        guard words > 1 else { return previous }
        let recognizer = NLLanguageRecognizer()
        if words <= 4 { recognizer.languageConstraints = [.english, .german] }
        recognizer.processString(text)
        guard let (language, sureness) = recognizer.languageHypotheses(withMaximum: 1).first, sureness >= 0.7
        else { return previous }
        return Locale.Language(identifier: language.rawValue)
    }

    @Sendable static func installedName(_ app: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return app }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

extension ScreenView {
    func label(of target: ScreenTarget?) -> String? {
        guard case .element(let id)? = target else { return nil }
        return elements.first { $0.id == id && !$0.label.isEmpty }?.label
    }
}
