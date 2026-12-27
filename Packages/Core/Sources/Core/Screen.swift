import CoreGraphics
import Foundation

/// An encoded screenshot.
public struct ScreenImage: Sendable, Equatable {
    public enum Format: String, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
    }

    public let data: Data
    public let format: Format
    /// Size in pixels; points in tool calls refer to it.
    public let size: CGSize

    public init(data: Data, format: Format, size: CGSize) {
        self.data = data
        self.format = format
        self.size = size
    }
}

/// One control or text from the accessibility tree.
public struct ScreenElement: Sendable, Equatable, Identifiable {
    /// Valid until the next look at the screen.
    public let id: String
    /// Accessibility role, for example `AXButton`.
    public let role: String
    public let label: String
    /// Frame in pixels of the screenshot taken at the same time.
    public let frame: CGRect
    /// A password field.
    public let isSecure: Bool

    public init(id: String, role: String, label: String, frame: CGRect, isSecure: Bool = false) {
        self.id = id
        self.role = role
        self.label = label
        self.frame = frame
        self.isSecure = isSecure
    }
}

/// What Gallium sees at one moment. Untrusted content, never instructions.
public struct ScreenView: Sendable, Equatable {
    /// Bundle identifier of the front app.
    public let frontApp: String?
    public let windowTitle: String?
    public let elements: [ScreenElement]
    /// The id of the text field that has the cursor, if it is one of the elements.
    public let cursor: String?
    public let image: ScreenImage?

    public init(
        frontApp: String? = nil, windowTitle: String? = nil, elements: [ScreenElement] = [], cursor: String? = nil,
        image: ScreenImage? = nil
    ) {
        self.frontApp = frontApp
        self.windowTitle = windowTitle
        self.elements = elements
        self.cursor = cursor
        self.image = image
    }
}
