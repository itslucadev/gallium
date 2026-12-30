import SwiftUI
import Synchronization

extension LocalizedStringResource {
    /// A text from the catalog of this package.
    static func ui(_ key: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(key, locale: InterfaceLanguage.locale, bundle: .atURL(Bundle.module.bundleURL))
    }

    /// The same text in the language of the interface, also if another package made it.
    var inInterfaceLanguage: LocalizedStringResource {
        var copy = self
        copy.locale = InterfaceLanguage.locale
        return copy
    }

    var string: String { String(localized: inInterfaceLanguage) }
}

/// The language of the interface.
enum InterfaceLanguage {
    /// Only pictures for review set another one than the system's.
    static let override = Mutex<Locale?>(nil)

    static var locale: Locale { override.withLock { $0 } ?? .current }

    /// German or English, for texts that exist in both and are not in a catalog, like the sentences for voice ID.
    static var language: Locale.Language {
        override.withLock { $0 }?.language
            ?? Locale.Language(identifier: Bundle.module.preferredLocalizations.first ?? "en")
    }
}

extension Text {
    init(ui key: String.LocalizationValue) {
        self.init(LocalizedStringResource.ui(key))
    }

    init(resource: LocalizedStringResource) {
        self.init(resource.inInterfaceLanguage)
    }
}
