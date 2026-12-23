import Foundation

/// The license text of one component.
public struct LicenseNotice: Sendable, Equatable, Identifiable {
    public let name: String
    public let text: String
    public var id: String { name }

    public init(name: String, text: String) {
        self.name = name
        self.text = text
    }

    /// Reads every `<name>.txt` in a folder, sorted by name.
    public static func load(from folder: URL) throws -> [LicenseNotice] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "txt" }
            .map { LicenseNotice(name: $0.deletingPathExtension().lastPathComponent, text: try text(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func text(of file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }
}
