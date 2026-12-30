import CoreGraphics
import Foundation

/// Points to one element of the accessibility tree of a running app.
struct NodeRef: Hashable, @unchecked Sendable {
    // Holds an `AXUIElement`, which is immutable and may be used from any thread, or a plain value in tests.
    let base: AnyHashable
}

/// What a file icon stands for. Names can hide an ending or have none.
enum FileKind: Sendable, Equatable {
    case document, program
    /// It is a file, but what opens is not known, for example behind an alias.
    case unclear

    /// Files that run something when they are opened.
    static func isProgram(name: String) -> Bool {
        let name = FoldedText.fold(FoldedText.visible(name))
        return [
            ".command", ".tool", ".sh", ".zsh", ".bash", ".terminal", ".scpt", ".scptd", ".applescript", ".workflow",
            ".shortcut", ".csh", ".ksh", ".jnlp", ".action", ".pkg", ".mpkg", ".py", ".rb", ".pl", ".jar", ".app",
            ".fish", ".inetloc",
            ".fileloc",
        ].contains(where: name.hasSuffix)
    }

    /// Files that lead elsewhere or change settings.
    private static let unclearEndings: Set<String> = [
        "webloc", "url", "mobileconfig", "configprofile", "prefpane", "saver", "service", "safariextz", "dmg",
    ]

    init(_ url: URL) {
        let name = url.lastPathComponent
        guard !Self.unclearEndings.contains(url.pathExtension.lowercased()),
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isExecutableKey, .isAliasFileKey]),
            let isFolder = values.isDirectory, values.isAliasFile != true
        else {
            self = Self.isProgram(name: name) ? .program : .unclear
            return
        }
        self =
            Self.isProgram(name: name) || !isFolder && values.isExecutable == true
            ? .program : .document
    }
}

/// The attributes of one accessibility element, read at one moment.
struct AXNode: Sendable, Equatable {
    var role = ""
    var subrole = ""
    var title = ""
    var details = ""
    var help = ""
    var placeholder = ""
    var identifier = ""
    /// Never set for password fields.
    var value = ""
    var url: URL?
    /// The app this element starts, for example in the Dock.
    var opensApp: StartedApp?
    /// Nil if it is no file, or if that is unknown.
    var file: FileKind?
    /// In points, from the top left corner of the main display.
    var frame = CGRect.zero
    var isEnabled = true
    var isSelected = false
    var selectionLength = 0
    /// Only menu items have one.
    var shortcut: KeyCombo?
    var children: [NodeRef] = []
    var parent: NodeRef?
    // Only windows and apps have these.
    var defaultButton: NodeRef?
    var focusedWindow: NodeRef?
    var focusedElement: NodeRef?
    var menuBar: NodeRef?
}

enum PressResult: Sendable {
    case pressed
    /// The element cannot be pressed this way; nothing happened.
    case unsupported
    /// No clear answer. The press may have worked, so it must not be repeated.
    case uncertain
}

/// Seam over the accessibility API. Calls block until the other app answers.
protocol AccessibilityAccess: Sendable {
    /// Checks the permission without asking for it.
    var isTrusted: Bool { get }
    /// Some app or the system hides all typing, as password fields do.
    var isSecureInputActive: Bool { get }
    func application(_ process: pid_t) -> NodeRef
    /// Nil if the element is gone.
    func node(_ ref: NodeRef) -> AXNode?
    /// What is selected in a list, also rows that are out of view. Nil if it does not tell.
    func selected(in ref: NodeRef) -> [NodeRef]?
    func element(at point: CGPoint) -> NodeRef?
    func process(of ref: NodeRef) -> pid_t?
    func press(_ ref: NodeRef) -> PressResult
    /// Gives the element the keyboard focus.
    func focus(_ ref: NodeRef) -> Bool
}
