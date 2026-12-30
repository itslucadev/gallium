import Core
import CoreGraphics
import Foundation

/// Everything the safety gate may know about one element. All texts are untrusted.
struct ElementFacts: Sendable, Equatable {
    var ref: NodeRef?
    var role = ""
    var subrole = ""
    /// The name a user would give it.
    var label = ""
    /// Whether the label is its own. False if it is empty or only borrowed from a text beside it.
    var isNamed = false
    /// Taken from a text beside it. Only a whole window shows such texts, so checks of a single element ignore it.
    var isLabelBorrowed = false
    /// Every other text that hints at what it does: identifiers, help, the texts inside, the address of a link.
    var hints: [String] = []
    static let maxValue = 500
    /// What a text field holds, shortened to `maxValue`. Empty for password fields.
    var value = ""
    /// In points.
    var frame = CGRect.zero
    var isEnabled = true
    /// Part of a web page, whose author decides about role and label.
    var isWeb = false
    var selectionLength = 0
    var owner = Owner()
    /// The app it starts.
    var opensApp: StartedApp?
    var file: FileKind?
    /// Where a click leads, if it is a link or inside one.
    var link: Link?
    /// Names of what it is in, from the inside out: panels, or the menus it was reached through.
    var containers: [String] = []

    enum Link: Sendable, Equatable {
        case to(URL)
        case unreadable
    }

    /// Bundle identifier of the app that owns it.
    var app: String? {
        get { owner.bundleIdentifier }
        set { owner.bundleIdentifier = newValue }
    }

    /// Found below a point and not chosen from the list.
    var isFromPoint = false

    var texts: [String] { [label] + hints }

    private var ownLabel: String { isLabelBorrowed ? "" : label }

    var isTextEntry: Bool { Self.textEntryRoles.contains(role) }

    /// A native field for one line, such as a name or an address. What it holds takes effect as a whole.
    var isLine: Bool { isTextEntry && !isWeb && role != "AXTextArea" }

    /// A password field, also while its content is made visible.
    var isSecret: Bool { subrole == "AXSecureTextField" || isTextEntry && texts.contains(where: RiskWords.namesSecret) }

    /// The same element with the same meaning. Content, position and selection may differ.
    func isSame(as other: ElementFacts) -> Bool {
        ref == other.ref && role == other.role && subrole == other.subrole && ownLabel == other.ownLabel
            && hints == other.hints && link == other.link && file == other.file && opensApp == other.opensApp
            && app == other.app && isEnabled == other.isEnabled
    }

    /// Controls that are normally named by a text beside them. An unnamed button is not: the text next to a bin icon
    /// says what would be deleted, not that it would.
    static let rolesNamedByNeighbours: Set<String> = [
        "AXCheckBox", "AXRadioButton", "AXSwitch", "AXToggle", "AXPopUpButton", "AXSlider", "AXIncrementor",
        "AXDisclosureTriangle",
    ]
    static let textEntryRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    static let pressableRoles: Set<String> = [
        "AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox",
        "AXRadioButton", "AXSwitch", "AXToggle", "AXTab", "AXTabButton", "AXDockItem", "AXDisclosureTriangle",
        "AXIncrementor", "AXSlider", "AXColorWell",
    ]
}

/// One look at the screen with what only Gallium's own code needs beside the view for the model.
struct ScreenState: Sendable {
    var view = ScreenView()
    var app: RunningApp?
    var window: NodeRef?
    /// By `ScreenElement.id`.
    var elements: [String: ElementFacts] = [:]
    /// Where typed text goes. Nil if unknown.
    var focus: ElementFacts?
    /// What Return presses in the front window.
    var defaultButton: ElementFacts?
    /// The highlighted item of an open menu; Return and Space choose it.
    var selectedMenuItem: ElementFacts?
    var hasOpenMenu = false
    /// Selected rows or icons, for example files in Finder.
    var selection: [ElementFacts] = []
    /// The same for the list with the cursor, but complete: `selection` ends where a long window is cut off.
    /// Nil if it does not tell, which is not the same as nothing.
    var selectedInFocus: Set<NodeRef>?
    /// Everything in the window that can have selected rows.
    var lists: [NodeRef] = []
    /// Whether more is selected in Finder than `selection` tells.
    var mayHideSelection = false
    /// Titles of the front app's menu items by shortcut.
    var shortcuts: [KeyCombo: String] = [:]
    var isSecureInputActive = false
    /// The display in the screenshot, in points.
    var display = CGRect.zero
    /// Pixels of the screenshot per point.
    var scale: CGFloat = 1
    /// Coarse picture of the display, to tell whether something changed.
    var imprint: Imprint?
    var hasMoreElements = false
    /// Whether a part of the window did not answer.
    var hasUnreadElements = false
    /// Whether text that is scrolled out of view speaks of money, or could not be read. The model is not told.
    var mayHideMoney = false
    /// Just out of view a web page says that going on agrees to terms.
    var hasTermsNearby = false
    /// Addresses of the web pages in the window, without the pages embedded in them.
    var pages: [URL] = []
    var filePanel: FilePanel?

    /// The system's dialogs for choosing a file.
    enum FilePanel: String, Sendable {
        case open = "open-panel"
        case save = "save-panel"
    }

    var links: [URL] {
        elements.values.compactMap { if case .to(let url) = $0.link { url } else { nil } }
    }

    /// Turns a pixel of the screenshot into a point on the screen.
    func point(_ pixel: CGPoint) -> CGPoint? {
        let point = CGPoint(x: display.minX + pixel.x / scale, y: display.minY + pixel.y / scale)
        return display.contains(point) ? point : nil
    }

    /// Whether keys would hit the same: the cursor, the chosen menu item and everything selected.
    /// - Parameter opensAddress: The key only goes to a browser's address field. That completes what was typed and
    ///   offers a list, both a moment later and by itself.
    func hasSameCursor(as other: ScreenState, opensAddress: Bool) -> Bool {
        guard focus?.ref == other.focus?.ref, hasOpenMenu == other.hasOpenMenu,
            selectedMenuItem?.ref == other.selectedMenuItem?.ref
        else { return false }
        return opensAddress
            || focus?.selectionLength == other.focus?.selectionLength && selectedInFocus == other.selectedInFocus
                && Set(selection.map(\.ref)) == Set(other.selection.map(\.ref))
    }

    /// Whether both states look the same to a model.
    func looksLike(_ other: ScreenState) -> Bool {
        guard view.frontApp == other.view.frontApp, view.windowTitle == other.view.windowTitle,
            view.elements == other.view.elements, focus?.ref == other.focus?.ref, focus?.value == other.focus?.value
        else { return false }
        guard let imprint, let otherImprint = other.imprint else { return true }
        return imprint.isClose(to: otherImprint)
    }
}

/// A tiny grey version of a screenshot. Survives compression noise and a blinking cursor.
struct Imprint: Sendable, Equatable {
    static let columns = 64
    static let rows = 40
    let cells: [UInt8]

    init(cells: [UInt8]) {
        self.cells = cells
    }

    init?(_ image: CGImage) {
        var cells = [UInt8](repeating: 0, count: Self.columns * Self.rows)
        let isDrawn = cells.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: Self.columns, height: Self.rows, bitsPerComponent: 8,
                    bytesPerRow: Self.columns, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: Self.columns, height: Self.rows))
            return true
        }
        guard isDrawn else { return nil }
        self.cells = cells
    }

    /// Ignores the top row, where the menu bar clock ticks.
    func isClose(to other: Imprint) -> Bool {
        guard cells.count == other.cells.count else { return false }
        return !zip(cells, other.cells).dropFirst(Self.columns).contains { abs(Int($0) - Int($1)) > 6 }
    }
}

extension ScreenView {
    /// Whether both show the same, whatever their pictures. What was judged about one holds for the other.
    func shows(sameAs other: ScreenView) -> Bool {
        frontApp == other.frontApp && windowTitle == other.windowTitle && elements == other.elements
    }
}
