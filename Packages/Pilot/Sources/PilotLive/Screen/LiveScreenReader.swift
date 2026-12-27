import Core
import CoreGraphics
import Foundation
import Pilot

/// Reads the front window through accessibility and takes a screenshot of its display.
/// Runs on a queue of its own, because accessibility calls block until the other app answers.
actor LiveScreenReader: ScreenReader {
    private static let maxElements = 250
    private static let maxHiddenSelection = 50
    private static let maxNodes = 3000
    /// For rows out of view, which are only searched for prices.
    private static let maxHiddenNodes = 500
    /// How far out of view terms still belong to a button that can be seen. Forms at the foot of a page do not.
    private static let nearby: CGFloat = 400
    private static let timeLimit = Duration.seconds(1.5)

    private let queue = DispatchSerialQueue(label: "app.getgallium.screen", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let access: any AccessibilityAccess
    private let capture: any ScreenCapturing
    private let apps: any AppControlling
    /// Gallium itself. Its windows are neither read nor in the picture.
    private let ownApp: String?
    private let elements: ElementReader
    /// Ids stay the same while an element exists and are never given to another one, so an old id cannot hit a new
    /// button.
    private var ids: [NodeRef: String] = [:]
    private var lastID = 0
    private var menus: (process: pid_t, shortcuts: [KeyCombo: String])?
    private(set) var last: ScreenState?
    /// Some apps do not say where the cursor is. Then it is in the text field that was clicked last.
    private var clickedField: (process: pid_t, window: NodeRef?, field: NodeRef)?

    init(access: any AccessibilityAccess, capture: any ScreenCapturing, apps: any AppControlling, ownApp: String? = nil)
    {
        self.access = access
        self.capture = capture
        self.apps = apps
        self.ownApp = ownApp
        elements = ElementReader(access: access)
    }

    func look() async throws -> ScreenView { try await observe(withImage: true).view }

    /// Reads the screen. Without an image it keeps the geometry of the last screenshot, so points stay valid.
    func observe(withImage: Bool) async throws -> ScreenState {
        guard access.isTrusted else { throw Problem.permissionMissing(.accessibility) }
        if withImage, !capture.isPermitted { throw Problem.permissionMissing(.screenRecording) }

        let start = ContinuousClock.now
        var state = ScreenState()
        state.app = await apps.frontmost()
        state.isSecureInputActive = access.isSecureInputActive
        let showsSecrets = KnownApps.contains(KnownApps.secrets, state.app?.bundleIdentifier)
        let isOwn = ownApp != nil && state.app?.bundleIdentifier == ownApp
        var found: [Found] = []
        var title: String?
        var windowFrame: CGRect?
        if let app = state.app, !showsSecrets, !isOwn {
            let root = access.application(app.process)
            let node = access.node(root)
            state.window = node?.focusedWindow
            let window = state.window.flatMap(access.node)
            title = window?.title
            windowFrame = window?.frame
            found = read(root: node, window: state.window, state: &state)
            readFocus(node, window: window, state: &state)
            state.shortcuts = shortcuts(process: app.process, menuBar: node?.menuBar)
        }

        PilotTiming.observe.took(since: start, count: found.count)

        let image = withImage ? try await photograph(&state, around: windowFrame) : nil
        if !withImage, let last {
            state.display = last.display
            state.scale = last.scale
        }

        var facts = found.map(\.facts)
        ElementReader.borrowNames(for: &facts)
        found = zip(found, facts).map { Found(ref: $0.ref, facts: $1) }

        var newIDs: [NodeRef: String] = [:]
        var list: [ScreenElement] = []
        for item in found where newIDs[item.ref] == nil {
            let id = ids[item.ref] ?? nextID()
            newIDs[item.ref] = id
            state.elements[id] = item.facts
            list.append(describe(item.facts, id: id, in: state))
        }
        ids = newIDs
        state.view = ScreenView(
            frontApp: isOwn ? nil : state.app?.bundleIdentifier,
            windowTitle: title.map { ElementReader.clean($0, limit: 200) },
            elements: list,
            cursor: state.focus.flatMap { $0.isTextEntry ? $0.ref : nil }.flatMap { newIDs[$0] }, image: image)
        last = state
        return state
    }

    /// Adds a picture to what was just read, without reading it all again.
    func addPicture(to state: ScreenState) async throws -> ScreenState {
        guard capture.isPermitted else { throw Problem.permissionMissing(.screenRecording) }
        var state = state
        let geometry = (state.display, state.scale)
        let image = try await photograph(&state, around: state.window.flatMap(access.node)?.frame)
        // The places in the list are measured in pixels of the picture.
        guard geometry == (state.display, state.scale) else { return try await observe(withImage: true) }
        state.view = ScreenView(
            frontApp: state.view.frontApp, windowTitle: state.view.windowTitle, elements: state.view.elements,
            cursor: state.view.cursor, image: image)
        last = state
        return state
    }

    /// Which app and window are in front, and nothing about what is in them. For steps that do not depend on it.
    func glance() async throws -> ScreenState {
        guard access.isTrusted else { throw Problem.permissionMissing(.accessibility) }
        var state = ScreenState()
        state.app = await apps.frontmost()
        state.isSecureInputActive = access.isSecureInputActive
        state.view = ScreenView(frontApp: state.app?.bundleIdentifier)
        return state
    }

    private func photograph(_ state: inout ScreenState, around frame: CGRect?) async throws -> ScreenImage {
        let start = ContinuousClock.now
        defer { PilotTiming.picture.took(since: start) }
        let picture: CapturedDisplay
        do {
            picture = try await capture.capture(around: frame, hiding: KnownApps.secrets)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Problem.unexpected(detail: "screen capture: \((error as NSError).domain) \((error as NSError).code)")
        }
        let size = CGSize(width: picture.image.width, height: picture.image.height)
        state.display = picture.frame
        state.scale = size.width / max(picture.frame.width, 1)
        state.imprint = Imprint(picture.image)
        guard let data = try? picture.image.jpeg() else { throw Problem.unexpected(detail: "screenshot encoding") }
        return ScreenImage(data: data, format: .jpeg, size: size)
    }

    private struct Found {
        let ref: NodeRef
        let facts: ElementFacts
    }

    private func nextID() -> String {
        lastID += 1
        return "e\(lastID)"
    }

    private func describe(_ facts: ElementFacts, id: String, in state: ScreenState) -> ScreenElement {
        let isSecure = facts.isSecret
        var label = facts.label
        if facts.isTextEntry, !isSecure, !facts.value.isEmpty {
            label += (label.isEmpty ? "" : ": ") + ElementReader.clean(facts.value, limit: 300)
        }
        let frame = CGRect(
            x: (facts.frame.minX - state.display.minX) * state.scale,
            y: (facts.frame.minY - state.display.minY) * state.scale, width: facts.frame.width * state.scale,
            height: facts.frame.height * state.scale)
        return ScreenElement(id: id, role: facts.role, label: label, frame: frame.integral, isSecure: isSecure)
    }

    /// Open menus first, then the window, then the menu bar.
    private func read(root: AXNode?, window: NodeRef?, state: inout ScreenState) -> [Found] {
        guard let root else { return [] }
        var found: [Found] = []
        var budget = Self.maxNodes
        var hiddenBudget = Self.maxHiddenNodes
        let deadline = ContinuousClock.now + Self.timeLimit
        let top = ElementReader.Surroundings()
        let owner = state.app?.owner ?? Owner()

        func findTerms(_ node: AXNode, ref: NodeRef, isWeb: Bool, clip: CGRect?, state: inout ScreenState) {
            guard isWeb, !state.hasTermsNearby, ["AXStaticText", "AXHeading", "AXCheckBox"].contains(node.role),
                !node.frame.isEmpty,
                clip.map({ $0.insetBy(dx: -Self.nearby, dy: -Self.nearby).intersects(node.frame) }) ?? true
            else { return }
            // The label of a box is often a text inside it.
            let facts = elements.facts(of: node, ref: ref, in: top, owner: owner)
            // The facts are shortened and without line breaks, so the texts themselves count too.
            // One that is too long to read in time is most likely a contract.
            let texts = [node.title, node.details, node.value] + facts.texts
            state.hasTermsNearby = texts.contains { $0.utf8.count > 20_000 || RiskWords.agreesToTerms($0) }
        }

        /// Looks for prices and terms in a row out of view. Long lists of apps are no reason to ask, long web pages may
        /// be a cart.
        func searchHidden(_ ref: NodeRef, isWeb: Bool, clip: CGRect?, depth: Int, state: inout ScreenState) {
            guard !state.mayHideMoney || isWeb && !state.hasTermsNearby else { return }
            guard hiddenBudget > 0, depth < 80, ContinuousClock.now < deadline else {
                if isWeb { state.mayHideMoney = true }
                return
            }
            hiddenBudget -= 1
            guard let node = access.node(ref) else {
                state.mayHideMoney = true
                return
            }
            findTerms(node, ref: ref, isWeb: isWeb, clip: clip, state: &state)
            if [node.title, node.details, node.value].contains(where: RiskWords.namesMoney) {
                state.mayHideMoney = true
            }
            for child in node.children {
                searchHidden(child, isWeb: isWeb, clip: clip, depth: depth + 1, state: &state)
            }
        }

        func walk(
            _ ref: NodeRef, clip: CGRect?, in place: ElementReader.Surroundings, depth: Int, state: inout ScreenState
        ) {
            guard budget > 0, found.count < Self.maxElements, depth < 80, ContinuousClock.now < deadline else {
                state.hasMoreElements = true
                return
            }
            budget -= 1
            guard let node = access.node(ref) else {
                state.hasUnreadElements = true
                state.mayHideMoney = true
                return
            }
            if node.role == "AXWebArea", !place.isWeb, let page = node.url { state.pages.append(page) }
            if let panel = [ScreenState.FilePanel.open, .save].first(where: { node.identifier.contains($0.rawValue) }) {
                state.filePanel = panel
            }
            let isVisible = !node.frame.isEmpty && (clip.map(node.frame.intersects) ?? true)
            let isControl = ElementFacts.pressableRoles.contains(node.role)
            let isTextEntry = ElementFacts.textEntryRoles.contains(node.role)
            let isText = ["AXStaticText", "AXHeading", "AXImage"].contains(node.role)
            if node.isSelected, ["AXRow", "AXCell", "AXImage", "AXGroup", "AXMenuItem"].contains(node.role) {
                let facts = elements.facts(of: node, ref: ref, in: place, owner: owner)
                if node.role == "AXMenuItem" { state.selectedMenuItem = facts } else { state.selection.append(facts) }
            }
            if ["AXOutline", "AXTable", "AXList"].contains(node.role) { state.lists.append(ref) }
            if isVisible, isControl || isTextEntry || isText {
                let facts = elements.facts(of: node, ref: ref, in: place, owner: owner)
                // Unnamed pictures tell a model nothing; unnamed controls can be seen in the screenshot.
                if isControl || isTextEntry || !facts.label.isEmpty { found.append(Found(ref: ref, facts: facts)) }
            }
            if !isVisible, isText || isControl || isTextEntry, !state.mayHideMoney {
                let facts = elements.facts(of: node, ref: ref, in: place, owner: owner)
                // Nearly every page has a "Subscribe" or "Order" somewhere, so from controls only a price counts.
                state.mayHideMoney = (facts.texts + [facts.value])
                    .contains(where: isText ? RiskWords.namesMoney : RiskWords.namesCurrency)
            }
            if !isVisible { findTerms(node, ref: ref, isWeb: place.isWeb, clip: clip, state: &state) }
            // What is inside a control belongs to its label. Lists keep only what can be seen.
            if isTextEntry || node.role == "AXStaticText" || isControl && !hasMenu(node) { return }
            if !isVisible, ["AXRow", "AXCell"].contains(node.role) {
                searchHidden(ref, isWeb: place.isWeb, clip: clip, depth: depth, state: &state)
                return
            }
            let clip =
                node.role == "AXScrollArea" && !node.frame.isEmpty ? node.frame.intersection(clip ?? node.frame) : clip
            let inside = place.entering(node)
            for child in node.children { walk(child, clip: clip, in: inside, depth: depth + 1, state: &state) }
        }

        for child in root.children where access.node(child)?.role == "AXMenu" {
            state.hasOpenMenu = true
            walk(child, clip: nil, in: top, depth: 0, state: &state)
        }
        for item in root.menuBar.flatMap(access.node)?.children ?? [] {
            guard let node = access.node(item) else { continue }
            let facts = elements.facts(of: node, ref: item, in: top, owner: owner)
            found.append(Found(ref: item, facts: facts))
            if node.isSelected {
                state.hasOpenMenu = true
                let place = top.entering(node)
                for child in node.children { walk(child, clip: nil, in: place, depth: 0, state: &state) }
            }
        }
        if let window {
            walk(window, clip: access.node(window)?.frame, in: top, depth: 0, state: &state)
        }
        return found
    }

    /// Buttons that show their menu as a child stay readable while it is open.
    private func hasMenu(_ node: AXNode) -> Bool {
        ["AXPopUpButton", "AXMenuButton", "AXMenuItem"].contains(node.role)
            && node.children.contains { access.node($0).map { $0.role == "AXMenu" && !$0.frame.isEmpty } ?? false }
    }

    private func readFocus(_ root: AXNode?, window: AXNode?, state: inout ScreenState) {
        let owner = state.app?.owner ?? Owner()
        state.focus = state.app.flatMap { focus(in: $0, root) }
        let selected = root?.focusedElement.flatMap(access.selected)
        state.selectedInFocus = selected.map { Set($0) }
        // Only there keys open whatever is selected, so the gate has to know all of it.
        if KnownApps.contains([KnownApps.finder], state.app?.bundleIdentifier) {
            readFinderSelection(focus: root?.focusedElement, selected: selected ?? [], state: &state)
        }
        state.defaultButton = window?.defaultButton.flatMap { elements.facts(of: $0, owner: owner) }
    }

    /// Adds what is selected out of view. Every list has to tell: in the sidebar something is always selected, which says
    /// nothing about the files.
    private func readFinderSelection(focus: NodeRef?, selected inFocus: [NodeRef], state: inout ScreenState) {
        let answers = state.lists.map(access.selected)
        let selected = Set(inFocus + answers.flatMap { $0 ?? [] })
        let known = Set(state.selection.compactMap(\.ref))
        let hidden = selected.subtracting(known)
        let owner = state.app?.owner ?? Owner()
        let facts = hidden.prefix(Self.maxHiddenSelection).compactMap { elements.facts(of: $0, owner: owner) }
        state.selection += facts
        // A cell is selected with its row.
        let isTold = known.allSatisfy { ref in
            selected.contains(ref) || access.node(ref)?.parent.map(selected.contains) == true
        }
        state.mayHideSelection =
            facts.count < hidden.count || !isTold || answers.isEmpty || answers.contains { $0 == nil }
            || state.hasUnreadElements
            // Perhaps the list of files was not even found, unless the cursor is in it. The sidebar is the first list.
            || state.hasMoreElements && (inFocus.isEmpty || state.lists.count < 2 || focus == state.lists.first)
    }

    /// Reads the whole menu bar once per app, since it can hold hundreds of items.
    private func shortcuts(process: pid_t, menuBar: NodeRef?) -> [KeyCombo: String] {
        if let menus, menus.process == process { return menus.shortcuts }
        var result: [KeyCombo: String] = [:]
        var queue = menuBar.map { [$0] } ?? []
        var budget = 800
        while let ref = queue.popLast(), budget > 0 {
            budget -= 1
            guard let node = access.node(ref) else { continue }
            if let shortcut = node.shortcut, !node.title.isEmpty {
                // The same shortcut twice: keep both names, the gate judges all of them.
                result[shortcut] = [result[shortcut], ElementReader.clean(node.title, limit: 80)].compactMap(\.self)
                    .joined(separator: " / ")
            }
            queue += node.children
        }
        if !result.isEmpty { menus = (process, result) }
        return result
    }

    // MARK: - Checks right before acting

    /// The element as it is now.
    func current(_ facts: ElementFacts) -> ElementFacts? {
        facts.ref.flatMap { elements.facts(of: $0, owner: facts.owner) }
    }

    func isReachable(_ ref: NodeRef, at point: CGPoint) -> Bool { elements.isReachable(ref, at: point) }

    func target(at point: CGPoint) async -> (facts: ElementFacts, process: pid_t)? {
        await elements.target(at: point) { [apps] in await apps.app(for: $0)?.owner ?? Owner() }
    }

    /// The control or link that a mouse click on the element would really press: one inside it or around it.
    func hit(on target: ElementFacts, at point: CGPoint) async -> ElementFacts? {
        guard !target.isFromPoint, let own = target.ref, let found = await self.target(at: point)?.facts,
            let ref = found.ref, ref != own, found.link != nil || ElementFacts.pressableRoles.contains(found.role),
            isInside(ref, own) || isInside(own, ref)
        else { return nil }
        return found
    }

    /// Where typed text would go right now.
    func currentFocus() async -> (process: pid_t, facts: ElementFacts?, isSecure: Bool)? {
        guard let app = await apps.frontmost() else { return nil }
        return (app.process, focus(in: app, access.node(access.application(app.process))), access.isSecureInputActive)
    }

    private func focus(in app: RunningApp, _ root: AXNode?) -> ElementFacts? {
        if let focus = root?.focusedElement { return elements.facts(of: focus, owner: app.owner) }
        guard let clickedField, clickedField.process == app.process, clickedField.window == root?.focusedWindow,
            // It may be gone, and its number may belong to something else by now.
            let facts = elements.facts(of: clickedField.field, owner: app.owner), facts.isTextEntry, !facts.isSecret
        else { return nil }
        return facts
    }

    /// The mouse has just pressed this, or something else if it is nil.
    func hasClicked(_ field: NodeRef?) async {
        guard let field, let app = await apps.frontmost() else {
            clickedField = nil
            return
        }
        clickedField = (app.process, access.node(access.application(app.process))?.focusedWindow, field)
    }

    /// What Return would press right now.
    func currentDefaultButton() async -> ElementFacts? {
        guard let app = await apps.frontmost() else { return nil }
        let window = access.node(access.application(app.process))?.focusedWindow.flatMap(access.node)
        return window?.defaultButton.flatMap { elements.facts(of: $0, owner: app.owner) }
    }

    /// Whether `ref` is `container` or a part of it.
    func isInside(_ ref: NodeRef, _ container: NodeRef) -> Bool { elements.ancestors(of: ref).contains(container) }

    func windowFrame(of state: ScreenState) -> CGRect? { state.window.flatMap(access.node)?.frame }

    func press(_ ref: NodeRef) -> PressResult { access.press(ref) }
    func focus(_ ref: NodeRef) -> Bool { access.focus(ref) }
}
