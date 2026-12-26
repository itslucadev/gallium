import Models
import SwiftUI

public enum SettingsSection: String, CaseIterable, Sendable, Identifiable {
    case general, listening, voice, model, privacy, about

    public var id: String { rawValue }

    /// Where the key of a service is entered.
    static func holding(_ service: String) -> SettingsSection { service == "ElevenLabs" ? .voice : .model }

    /// The section that an arrow key leads to; nil at both ends and for the other directions.
    func neighbor(_ direction: MoveCommandDirection) -> SettingsSection? {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return nil }
        return switch direction {
        case .up where index > 0: all[index - 1]
        case .down where index < all.count - 1: all[index + 1]
        default: nil
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .general: .ui("settings.general")
        case .listening: .ui("settings.listening")
        case .voice: .ui("settings.voice")
        case .model: .ui("settings.model")
        case .privacy: .ui("settings.privacy")
        case .about: .ui("about.title")
        }
    }

    var tile: IconTile {
        switch self {
        case .general: IconTile(symbol: "gearshape.fill", colors: .gray, scale: 0.64)
        case .listening: IconTile(symbol: "mic.fill", colors: .orange)
        case .voice: IconTile(symbol: "speaker.wave.2.fill", colors: .red, scale: 0.54)
        case .model: IconTile(symbol: "sparkles", colors: .purple, scale: 0.64)
        case .privacy: IconTile(symbol: "hand.raised.fill", colors: .blue)
        case .about: IconTile(symbol: "info.circle.fill", colors: .teal, scale: 0.66)
        }
    }
}

/// Which page is open; shared with the cards and the menu that lead here.
@MainActor
@Observable
final class SettingsPlace {
    /// Choosing a section always shows its first page.
    var section = SettingsSection.general { didSet { path = [] } }
    /// Pages opened from the about page.
    var path: [LicensePage] = []
}
