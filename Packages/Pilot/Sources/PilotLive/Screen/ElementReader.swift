import CoreGraphics
import Foundation

/// Turns accessibility nodes into facts, the same way for reading a window and for checking a single target.
struct ElementReader: Sendable {
    let access: any AccessibilityAccess

    /// Everything known about one element, read fresh. Nil if it is gone.
    func facts(of ref: NodeRef, owner: Owner) -> ElementFacts? {
        guard let node = access.node(ref) else { return nil }
        return facts(of: node, ref: ref, in: surroundings(of: node), owner: owner)
    }

    /// What an element is in.
    struct Surroundings: Sendable {
        var isWeb = false
        var link: ElementFacts.Link?
        /// From the inside out.
        var containers: [String] = []

        /// For the children of `node`.
        func entering(_ node: AXNode) -> Surroundings {
            var inside = self
            inside.isWeb = isWeb || node.role == "AXWebArea"
            if node.role == "AXLink" { inside.link = Self.link(node) }
            if let name = Self.name(node) { inside.containers = [name] + containers.prefix(11) }
            return inside
        }

        static func link(_ node: AXNode) -> ElementFacts.Link { node.url.map { .to($0) } ?? .unreadable }

        static func name(_ node: AXNode) -> String? {
            guard !["AXWindow", "AXWebArea", "AXApplication"].contains(node.role) else { return nil }
            return [node.title, node.details].first { !$0.isEmpty && $0.count < 60 }
        }
    }

    func facts(of node: AXNode, ref: NodeRef, in place: Surroundings, owner: Owner) -> ElementFacts {
        var facts = ElementFacts(ref: ref, role: node.role, subrole: node.subrole)
        let isTextEntry = facts.isTextEntry
        facts.opensApp = node.opensApp
        facts.file = node.file
        let inside = isTextEntry ? [] : texts(inside: node, of: &facts)
        // A web area or window is not named by the page inside it.
        let own = [node.title, node.details].filter { !$0.isEmpty }
        let shown = isTextEntry || Double(node.value) != nil ? "" : node.value
        lazy var fallbacks = [
            shown, inside.joined(separator: " "), node.placeholder, node.help, Self.words(in: node.identifier),
            Self.subroleNames[node.subrole] ?? "",
        ]
        let name =
            own.first { !Self.clean($0, limit: 1).isEmpty } ?? fallbacks.first { !Self.clean($0, limit: 1).isEmpty }
        facts.label = Self.clean(name ?? "", limit: 200)
        facts.isNamed = !facts.label.isEmpty
        // The end of a long name must not get lost.
        let rest = (name ?? "").count > 200 ? [name ?? ""] : []
        facts.hints = ([node.title, node.details, node.help, node.placeholder, node.identifier, shown] + inside + rest)
            .map { Self.clean($0, limit: 2000) }.filter { !$0.isEmpty && $0 != facts.label }
        if let url = node.url, let hint = AddressRisk.hint(in: url) { facts.hints.append(hint) }
        if isTextEntry, node.subrole != "AXSecureTextField" {
            facts.value = String(node.value.prefix(ElementFacts.maxValue))
        }
        facts.frame = node.frame
        facts.isEnabled = node.isEnabled
        facts.isWeb = place.isWeb || node.role == "AXWebArea"
        facts.link = node.role == "AXLink" ? Surroundings.link(node) : place.link
        facts.containers = place.containers
        facts.selectionLength = node.selectionLength
        facts.owner = owner
        return facts
    }

    /// What a click at the point hits: the control around it, or the element itself.
    /// Every text on the way counts as a hint.
    func target(at point: CGPoint, owner: (pid_t) async -> Owner) async -> (facts: ElementFacts, process: pid_t)? {
        guard let hit = access.element(at: point), let process = access.process(of: hit),
            let node = access.node(hit)
        else { return nil }
        let owner = await owner(process)
        var best = facts(of: node, ref: hit, in: surroundings(of: node), owner: owner)
        var texts = best.texts
        var current = node
        for _ in 0..<5 {
            if ElementFacts.pressableRoles.contains(best.role) || best.isTextEntry { break }
            guard let parent = current.parent, let parentNode = access.node(parent) else { break }
            let role = parentNode.role
            guard role != "AXWindow", role != "AXWebArea", role != "AXApplication" else { break }
            current = parentNode
            if ElementFacts.pressableRoles.contains(role) || role == "AXTextField" || role == "AXTextArea" {
                best = facts(of: parentNode, ref: parent, in: surroundings(of: parentNode), owner: owner)
                texts += best.texts
            }
        }
        best.hints = Array(Set(texts).subtracting([best.label, ""])).sorted()
        return (best, process)
    }

    /// Whether the element at the point is `ref`, inside it or around it, so that nothing else covers it.
    func isReachable(_ ref: NodeRef, at point: CGPoint) -> Bool {
        guard let hit = access.element(at: point) else { return false }
        return ancestors(of: hit).contains(ref) || ancestors(of: ref).contains(hit)
    }

    func ancestors(of ref: NodeRef) -> [NodeRef] {
        var result = [ref]
        while result.count < 15, let parent = access.node(result[result.count - 1])?.parent { result.append(parent) }
        return result
    }

    private func surroundings(of node: AXNode) -> Surroundings {
        var place = Surroundings()
        var current = node.parent.flatMap(access.node)
        for _ in 0..<60 {
            guard let node = current else { return place }
            if node.role == "AXWebArea" { break }
            if node.role == "AXLink", place.link == nil { place.link = Surroundings.link(node) }
            if place.containers.count < 12, let name = Surroundings.name(node) { place.containers.append(name) }
            current = node.parent.flatMap(access.node)
        }
        // Also if it is too deep to tell: pages nest without limit, native windows do not.
        place.isWeb = true
        return place
    }

    /// Texts and names below a control, for buttons made of an icon and a text. Rows keep their file there, too.
    private func texts(inside node: AXNode, of facts: inout ElementFacts) -> [String] {
        guard ElementFacts.pressableRoles.contains(node.role) || ["AXRow", "AXCell", "AXGroup"].contains(node.role)
        else {
            return []
        }
        var texts: [String] = []
        var level = node.children
        var budget = 30
        for _ in 0..<5 where !level.isEmpty {
            var next: [NodeRef] = []
            for child in level where budget > 0 {
                budget -= 1
                guard let child = access.node(child), child.role != "AXMenu", child.subrole != "AXSecureTextField"
                else {
                    continue
                }
                if facts.file == nil || child.file == .program { facts.file = child.file ?? facts.file }
                facts.opensApp = facts.opensApp ?? child.opensApp
                for text in [child.title, child.details, child.role == "AXStaticText" ? child.value : ""]
                where !text.isEmpty && !texts.contains(text) { texts.append(text) }
                next += child.children
            }
            level = next
        }
        return texts
    }

    /// Names the unnamed controls after the nearest text on the same line, or else the nearest one just above.
    static func borrowNames(for list: inout [ElementFacts]) {
        let texts = list.filter { $0.role == "AXStaticText" && !$0.label.isEmpty }
        for index in list.indices where list[index].label.isEmpty {
            let frame = list[index].frame
            func distance(_ text: ElementFacts) -> CGFloat? {
                let sideways = max(text.frame.minX - frame.maxX, frame.minX - text.frame.maxX, 0)
                let isSameLine = abs(text.frame.midY - frame.midY) < max(frame.height, text.frame.height) / 2
                if isSameLine, sideways < 150 { return sideways }
                let gap = frame.minY - text.frame.maxY
                return (0..<20).contains(gap) && sideways == 0 ? 150 + gap : nil
            }
            let nearest = texts.compactMap { text in distance(text).map { (text.label, $0) } }.min { $0.1 < $1.1 }
            guard let nearest else { continue }
            list[index].label = nearest.0
            list[index].isLabelBorrowed = true
            list[index].isNamed = ElementFacts.rolesNamedByNeighbours.contains(list[index].role)
        }
    }

    /// Developers name controls for themselves: "newNoteButton". Generated identifiers say nothing.
    private static func words(in identifier: String) -> String {
        guard !identifier.isEmpty, !identifier.hasPrefix("_NS"), !identifier.contains(where: \.isNumber) else {
            return ""
        }
        let words = identifier.replacing(wordStart) { "\($0.output.1) \($0.output.2)" }
            .split { !$0.isLetter }
        return words.contains { $0.count >= 3 } ? words.joined(separator: " ") : ""
    }

    nonisolated(unsafe) private static let wordStart = /([a-z])([A-Z])/

    private static let subroleNames = [
        "AXCloseButton": "Close", "AXMinimizeButton": "Minimize", "AXZoomButton": "Zoom",
        "AXFullScreenButton": "Full screen", "AXIncrementArrow": "Increase", "AXDecrementArrow": "Decrease",
        "AXIncrementPage": "Page down", "AXDecrementPage": "Page up", "AXSearchField": "Search",
        "AXSortButton": "Sort",
    ]

    static func clean(_ text: String, limit: Int) -> String {
        String(FoldedText.visible(String(text.prefix(2000))).prefix(limit))
    }
}
