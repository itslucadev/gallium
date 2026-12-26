import Foundation

/// Gallium's amber as the accent of its own controls, whatever the user chose for the Mac.
enum Accent {
    /// macOS takes the `AccentColor` of an app only if the Mac's accent is "Multicolour". So this tells this process
    /// alone that it is; nothing is saved. The key is not documented: if a later macOS ignores it, the highlight in
    /// pop-up menus takes the Mac's accent, and switches and radio buttons stay amber through their tint.
    ///
    /// AppKit reads it only once, when the application object is created.
    static func useOwn() {
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleAccentColor"] = -2
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}
