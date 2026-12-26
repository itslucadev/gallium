import CoreGraphics
import Foundation

/// The Gallium tools, the same on every model route.
public enum ToolCall: Sendable, Equatable {
    /// Look at the screen.
    case look
    /// Open an app by name or bundle identifier.
    case openApp(String)
    case openURL(URL)
    /// Quit an app the normal way: it can still ask about unsaved changes.
    case quitApp(String)
    case click(ScreenTarget, ClickKind)
    /// Type text into the target, or where the cursor is.
    case type(String, into: ScreenTarget?)
    /// Press a key with modifiers, for example `cmd+shift+n` or `return`.
    case press(String)
    case scroll(ScrollDirection, at: ScreenTarget?)
    /// Ask the user one short question.
    case ask(String)
    /// Show the whole plan as a checklist, or how far it is. Changes nothing on the Mac.
    case plan([PlanStep])
}

/// One line of the checklist.
public struct PlanStep: Sendable, Equatable {
    public let text: String
    public let isDone: Bool

    public init(_ text: String, isDone: Bool = false) {
        self.text = text
        self.isDone = isDone
    }
}

/// Where to act. Elements are preferred over points.
public enum ScreenTarget: Sendable, Equatable {
    /// `ScreenElement.id` from the last look.
    case element(String)
    /// Pixels in the last screenshot.
    case point(CGPoint)
}

public enum ClickKind: String, Sendable, CaseIterable { case single, double, right }

public enum ScrollDirection: String, Sendable, CaseIterable { case up, down, left, right }

/// A tool call as a model sent it, complete but not yet checked.
public struct ToolRequest: Sendable, Equatable {
    /// The model's own identifier, repeated with the result.
    public let id: String
    public let name: String
    /// JSON object as text.
    public let arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// What the model gets back from a tool.
public struct ToolResult: Sendable, Equatable {
    public enum Outcome: String, Sendable {
        case done
        /// The safety gate or the user said no.
        case refused
        case failed
    }

    public let outcome: Outcome
    /// For the model, not for the user.
    public let text: String
    /// Set after `look`.
    public let screen: ScreenView?

    public init(_ outcome: Outcome, text: String = "", screen: ScreenView? = nil) {
        self.outcome = outcome
        self.text = text
        self.screen = screen
    }
}

/// Runs Gallium tools. The safety gate sits inside, so no route can get around it.
public protocol Toolbox: Sendable {
    func run(_ call: ToolCall) async -> ToolResult
}
