import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct LiveAccessibility: AccessibilityAccess {
    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
        kAXPlaceholderValueAttribute, kAXIdentifierAttribute, kAXValueAttribute, kAXURLAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXEnabledAttribute, kAXSelectedAttribute, kAXSelectedTextRangeAttribute,
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXMenuItemCmdVirtualKeyAttribute,
        kAXChildrenAttribute, kAXVisibleRowsAttribute, kAXParentAttribute, kAXDefaultButtonAttribute,
        kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute, kAXMenuBarAttribute, "AXDOMIdentifier",
    ]

    var isTrusted: Bool { AXIsProcessTrusted() }
    var isSecureInputActive: Bool { IsSecureEventInputEnabled() }

    func application(_ process: pid_t) -> NodeRef {
        let app = AXUIElementCreateApplication(process)
        // A hanging app must not hang Gallium. Set on the system-wide element, this counts for all elements.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        // Browsers and apps built on them only describe their pages when asked to.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let identifier = NSRunningApplication(processIdentifier: process)?.bundleIdentifier
        if KnownApps.contains(KnownApps.browsers, identifier) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        return NodeRef(base: AnyHashable(app))
    }

    func node(_ ref: NodeRef) -> AXNode? {
        guard let element = element(ref) else { return nil }
        // Accessibility answers for the own process on the calling thread, but AppKit only works on the main thread.
        // It is enough to know whose element it is: Gallium's own windows are off limits.
        if process(of: ref) == getpid() { return AXNode(role: "AXUnknown") }
        var list: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, Self.attributes as CFArray, [], &list)
        guard error == .success, let list = list as? [AnyObject], list.count == Self.attributes.count else {
            return nil
        }
        // Missing attributes come back as an error value, which none of the casts below accept.
        let values = Dictionary(uniqueKeysWithValues: zip(Self.attributes, list))
        func text(_ name: String) -> String { values[name] as? String ?? "" }
        func link(_ name: String) -> NodeRef? { values[name].flatMap(Self.reference) }

        var node = AXNode()
        node.role = text(kAXRoleAttribute)
        node.subrole = text(kAXSubroleAttribute)
        node.title = text(kAXTitleAttribute)
        node.details = text(kAXDescriptionAttribute)
        node.help = text(kAXHelpAttribute)
        node.placeholder = text(kAXPlaceholderValueAttribute)
        node.identifier = [text(kAXIdentifierAttribute), text("AXDOMIdentifier")].filter { !$0.isEmpty }
            .joined(separator: " ")
        if node.subrole != kAXSecureTextFieldSubrole {
            node.value = text(kAXValueAttribute)
            if let number = values[kAXValueAttribute] as? NSNumber { node.value = number.stringValue }
        }
        node.url = values[kAXURLAttribute] as? URL
        // Links to files on web pages are links, not files.
        if let url = node.url, url.isFileURL, node.role != "AXWebArea", node.role != "AXLink" {
            if url.pathExtension.lowercased() == "app" {
                node.opensApp = LiveApps.started(by: url)
            } else {
                node.file = FileKind(url)
            }
        }
        node.frame = CGRect(
            origin: Self.value(values[kAXPositionAttribute], .cgPoint, CGPoint.zero),
            size: Self.value(values[kAXSizeAttribute], .cgSize, CGSize.zero))
        node.isEnabled = values[kAXEnabledAttribute] as? Bool ?? true
        node.isSelected = values[kAXSelectedAttribute] as? Bool ?? false
        node.selectionLength =
            Self.value(values[kAXSelectedTextRangeAttribute], .cfRange, CFRange(location: 0, length: 0)).length
        node.shortcut = Self.shortcut(
            character: text(kAXMenuItemCmdCharAttribute),
            modifiers: values[kAXMenuItemCmdModifiersAttribute] as? Int,
            virtualKey: values[kAXMenuItemCmdVirtualKeyAttribute] as? Int)
        // Long lists hold thousands of rows; only the visible ones matter.
        let children = values[kAXVisibleRowsAttribute] as? [AnyObject] ?? values[kAXChildrenAttribute] as? [AnyObject]
        node.children = (children ?? []).compactMap(Self.reference)
        node.parent = link(kAXParentAttribute)
        node.defaultButton = link(kAXDefaultButtonAttribute)
        node.focusedWindow = link(kAXFocusedWindowAttribute)
        node.focusedElement = link(kAXFocusedUIElementAttribute)
        node.menuBar = link(kAXMenuBarAttribute)
        return node
    }

    func selected(in ref: NodeRef) -> [NodeRef]? {
        // See `node`.
        guard let element = element(ref), process(of: ref) != getpid() else { return nil }
        var found: [NodeRef]?
        for attribute in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, attribute as CFString, &value) {
            case .success:
                guard let items = value as? [AnyObject] else { return nil }
                let refs = items.compactMap(Self.reference)
                guard refs.count == items.count else { return nil }
                found = (found ?? []) + refs
            case .noValue: found = found ?? []
            case .attributeUnsupported: break
            // Half an answer is none.
            default: return nil
            }
        }
        return found
    }

    func element(at point: CGPoint) -> NodeRef? {
        // See `node`. Only there, since the main thread should not wait for other apps.
        if Self.ownWindowCovers(point), !Thread.isMainThread {
            return DispatchQueue.main.sync { Self.anyElement(at: point) }
        }
        return Self.anyElement(at: point)
    }

    private static func ownWindowCovers(_ point: CGPoint) -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.contains { window in
            guard window[kCGWindowOwnerPID] as? pid_t == getpid(), let bounds = window[kCGWindowBounds],
                let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary)
            else { return false }
            return frame.contains(point)
        }
    }

    private static func anyElement(at point: CGPoint) -> NodeRef? {
        var element: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success else {
            return nil
        }
        return element.map { NodeRef(base: AnyHashable($0)) }
    }

    func process(of ref: NodeRef) -> pid_t? {
        var process: pid_t = 0
        guard let element = element(ref), AXUIElementGetPid(element, &process) == .success else { return nil }
        return process
    }

    func press(_ ref: NodeRef) -> PressResult {
        guard let element = element(ref) else { return .unsupported }
        return switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
        case .success: .pressed
        case .actionUnsupported, .invalidUIElement, .notImplemented: .unsupported
        default: .uncertain
        }
    }

    func focus(_ ref: NodeRef) -> Bool {
        guard let element = element(ref) else { return false }
        return AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
    }

    private func element(_ ref: NodeRef) -> AXUIElement? { ref.base.base as! AXUIElement? }

    private static func reference(_ value: AnyObject) -> NodeRef? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return NodeRef(base: AnyHashable(value as! AXUIElement))
    }

    private static func value<T: BitwiseCopyable>(_ object: AnyObject?, _ type: AXValueType, _ fallback: T) -> T {
        guard let object, CFGetTypeID(object) == AXValueGetTypeID() else { return fallback }
        var result = fallback
        AXValueGetValue(object as! AXValue, type, &result)
        return result
    }

    /// Menus describe their shortcuts with their own modifier bits: 1 shift, 2 option, 4 control, 8 no command.
    private static func shortcut(character: String, modifiers: Int?, virtualKey: Int?) -> KeyCombo? {
        let bits = modifiers ?? 0
        var set: KeyCombo.Modifiers = bits & 8 == 0 ? [.command] : []
        if bits & 1 != 0 { set.insert(.shift) }
        if bits & 2 != 0 { set.insert(.option) }
        if bits & 4 != 0 { set.insert(.control) }
        let named: [Int: KeyCombo.Named] = [
            kVK_Return: .return, kVK_Delete: .delete, kVK_ForwardDelete: .forwardDelete, kVK_Escape: .escape,
            kVK_Tab: .tab, kVK_Space: .space, kVK_UpArrow: .up, kVK_DownArrow: .down, kVK_LeftArrow: .left,
            kVK_RightArrow: .right,
        ]
        if let key = virtualKey.flatMap({ named[$0] }) { return KeyCombo(set, .named(key)) }
        switch character {
        case "\u{8}", "\u{7F}": return KeyCombo(set, .named(.delete))
        case "\r", "\u{3}": return KeyCombo(set, .named(.return))
        default:
            guard character.count == 1, let key = character.lowercased().first, key.isASCII, key > " " else {
                return nil
            }
            return KeyCombo(set, .character(key))
        }
    }
}
