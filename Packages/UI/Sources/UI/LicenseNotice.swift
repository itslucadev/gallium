import Foundation

/// The license text of one component.
public struct LicenseNotice: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable {
        case gallium
        /// A package inside the app.
        case component
        /// Downloaded by the app.
        case model
    }

    public let name: String
    /// Its short name, for example "MIT".
    public let license: String
    public let kind: Kind
    public let text: String
    public var id: String { name }

    public init(name: String, license: String, kind: Kind, text: String) {
        self.name = name
        self.license = license
        self.kind = kind
        self.text = text
    }

    /// The licenses of the texts in `docs/licenses`, as its README lists them.
    private static let licenses = [
        "Gallium": "GPL-3.0", "FluidAudio": "Apache-2.0", "PermissionFlow": "MIT", "Sparkle": "MIT",
    ]

    /// Reads every `<name>.txt` in a folder, sorted by name.
    public static func load(from folder: URL) throws -> [LicenseNotice] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "txt" }
            .map { file in
                let name = file.deletingPathExtension().lastPathComponent
                return LicenseNotice(
                    name: name, license: licenses[name] ?? "", kind: name == "Gallium" ? .gallium : .component,
                    text: try String(contentsOf: file, encoding: .utf8))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
