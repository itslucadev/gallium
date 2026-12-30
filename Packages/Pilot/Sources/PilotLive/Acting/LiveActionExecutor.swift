import Core
import CoreGraphics
import Foundation
import Pilot

/// Why an action did not happen. The text is for the model.
struct ActionFailure: Error, Equatable {
    let text: String
    /// Something may have happened before it failed.
    var isPartial = false

    static let changed = ActionFailure(
        text: "Not done: the screen changed in the meantime. Decide again with the new state.")
}

/// Clicks, types, scrolls and opens. Checks the target once more right before every event.
struct LiveActionExecutor: ActionExecutor {
    let reader: LiveScreenReader
    let input: any InputPosting
    let apps: any AppControlling
    let pointer: any PointerShowing
    var pace = Pace()

    /// Waiting times, short in tests.
    struct Pace: Sendable {
        var poll = Duration.milliseconds(80)
        var appStart = Duration.seconds(12)
        var appEnd = Duration.seconds(5)
        /// Until a browser that opened a page is asked to come to the front.
        var browserFront = Duration.milliseconds(500)
        /// Between pieces of typed text, so that slow apps keep up.
        var typing = Duration.milliseconds(12)
        var focus = Duration.milliseconds(600)
        /// For the user to finish typing to Gallium.
        var ownKeyboard = Duration.seconds(30)
        /// The user has let go of the mouse. Somebody who never does is waited for only this long.
        var quiet = Duration.milliseconds(300)
        var quietLimit = Duration.seconds(2)
    }

    func perform(_ approved: ApprovedCall, on screen: ScreenView) async throws {
        guard let state = await reader.last, state.view == screen else {
            throw Problem.unexpected(detail: "action for an old screen")
        }
        do {
            let action = try await Action.resolve(approved.call, in: state, reader: reader, apps: apps)
            try await perform(approved, action, in: state, run: Run(trust: .untrusted))
        } catch is ActionFailure {
            throw Problem.unexpected(detail: "action not possible")
        }
    }

    func perform(_ approved: ApprovedCall, _ action: Action, in state: ScreenState, run: Run) async throws {
        await pointer.think(false)
        do { try await carryOut(approved, action, in: state, run: run) } catch {
            await pointer.think(!run.isStopped)
            throw error
        }
        await pointer.think(true)
    }

    private func carryOut(_ approved: ApprovedCall, _ action: Action, in state: ScreenState, run: Run) async throws {
        try await run.checkpoint()
        switch approved.call {
        case .look, .ask, .plan: return
        case .openApp:
            guard let app = action.app else { throw ActionFailure(text: "App not found.") }
            try await open(app, run: run)
        case .quitApp:
            guard let app = action.app else { throw ActionFailure(text: "App not found.") }
            try await quit(app, run: run)
        case .openURL(let url):
            try await open(url, in: state.app, run: run)
        case .click(_, let kind):
            guard let target = action.target, let point = action.point else { throw ActionFailure.changed }
            try await click(target, hit: action.hit, at: point, kind, in: state, run: run)
        case .type(let text, _):
            try await run.usingInput { try await type(text, into: action, in: state, run: run) }
        case .press:
            guard let keys = action.keys else { throw ActionFailure(text: "Unknown key.") }
            try await run.usingInput { try await press(keys, in: state, run: run) }
        case .scroll(let direction, _):
            try await waitForMouse(run)
            try await run.usingInput { try await scroll(direction, action, in: state, run: run) }
        }
    }

    private func open(_ app: InstalledApp, run: Run) async throws {
        do { try await apps.open(app) } catch { throw ActionFailure(text: "The app could not be opened.") }
        let deadline = ContinuousClock.now + pace.appStart
        while await apps.frontmost()?.bundleIdentifier?.lowercased() != app.bundleIdentifier.lowercased() {
            guard .now < deadline else { throw ActionFailure(text: "The app did not come to the front.") }
            try await Task.sleep(for: pace.poll)
            try await run.checkpoint()
        }
    }

    /// In a new tab of the browser that the user is looking at, otherwise in the default one.
    private func open(_ url: URL, in front: RunningApp?, run: Run) async throws {
        let browser: RunningApp
        do { browser = try await apps.open(url, in: front.flatMap { $0.isBrowser ? $0 : nil }) } catch {
            throw ActionFailure(text: "The address could not be opened.")
        }
        // A browser that stays behind looks as if nothing had happened, and the model would try it again in the page
        // in front. The page is open either way, so this never fails.
        for limit in [pace.browserFront, pace.browserFront] {
            let deadline = ContinuousClock.now + limit
            while .now < deadline {
                if await apps.frontmost()?.process == browser.process { return }
                try await Task.sleep(for: pace.poll)
                try await run.checkpoint()
            }
            await apps.bringToFront(browser)
        }
    }

    private func quit(_ app: InstalledApp, run: Run) async throws {
        guard await apps.isRunning(app) else { throw ActionFailure(text: "This app is not open.") }
        await apps.quit(app)
        let deadline = ContinuousClock.now + pace.appEnd
        while await apps.isRunning(app) {
            guard .now < deadline else {
                throw ActionFailure(
                    text:
                        "The app is still open. Perhaps it asks about unsaved changes: that is for the user to decide.",
                    isPartial: true)
            }
            try await Task.sleep(for: pace.poll)
            try await run.checkpoint()
        }
    }

    // MARK: Mouse

    /// The user may work on while Gallium thinks, so a step must not get into the middle of a movement or a drag. Call
    /// it before the last checks: the user may have changed something.
    /// - Returns: Whether it had to wait.
    @discardableResult
    func waitForMouse(_ run: Run) async throws -> Bool {
        var hasWaited = false
        let deadline = ContinuousClock.now + pace.quietLimit
        while input.isButtonDown || .now < deadline && run.userIsQuietFor.map({ $0 < pace.quiet }) == true {
            hasWaited = true
            try await Task.sleep(for: pace.poll)
            try await run.checkpoint()
        }
        return hasWaited
    }

    private func click(
        _ target: ElementFacts, hit: ElementFacts?, at point: CGPoint, _ kind: ClickKind, in state: ScreenState,
        run: Run
    ) async throws {
        await pointer.show(at: point)
        try await run.checkpoint()
        try await checkTarget(target, clickedAt: point, in: state)

        // Pressing through accessibility hits exactly this element and leaves the user's pointer alone.
        if kind == .single, let ref = target.ref, ElementFacts.pressableRoles.contains(target.role) {
            try await run.checkpoint()
            await pointer.press()
            guard !run.isStopped else { throw CancellationError() }
            switch await reader.press(ref) {
            case .pressed, .uncertain: return
            case .unsupported: break
            }
        }
        try await waitForMouse(run)
        try await checkTarget(target, clickedAt: point, in: state)
        guard let ref = target.ref, await reader.isReachable(ref, at: point) else {
            throw ActionFailure(text: "Not done: something else covers the target.")
        }
        // The mouse presses what lies there, which must be what was judged.
        guard same(await reader.hit(on: target, at: point), hit) else { throw ActionFailure.changed }
        let before = input.pointer
        // No waiting between the last check and the click.
        guard !run.isStopped else { throw CancellationError() }
        input.post(.click(kind == .right ? .right : .left, point, count: kind == .double ? 2 : 1))
        input.post(.movePointer(before))
        await reader.hasClicked(target.isTextEntry ? ref : nil)
        await pointer.press()
    }

    private func checkTarget(_ target: ElementFacts, clickedAt point: CGPoint, in state: ScreenState) async throws {
        guard let now = await current(target, clickedAt: point), now.isSame(as: target) else {
            throw ActionFailure.changed
        }
        guard now.isEnabled else { throw ActionFailure(text: "Not done: the control is disabled.") }
        guard let app = state.app, await apps.frontmost()?.process == app.process else { throw ActionFailure.changed }
        try await checkLine(in: state)
    }

    /// The target as it is now, found the same way as before.
    private func current(_ target: ElementFacts, clickedAt point: CGPoint) async -> ElementFacts? {
        if target.isFromPoint { return await reader.target(at: point)?.facts }
        return await reader.current(target)
    }

    private func scroll(_ direction: ScrollDirection, _ action: Action, in state: ScreenState, run: Run) async throws {
        var area = action.target?.frame ?? .zero
        if area.height < 100 || area.width < 100 { area = await reader.windowFrame(of: state) ?? state.display }
        let point = action.point ?? CGPoint(x: area.midX, y: area.midY)
        await pointer.show(at: point)
        // Most of a page, so that some lines stay for orientation.
        let isVertical = direction == .up || direction == .down
        let distance = max(120, (isVertical ? area.height : area.width) * 0.8)
        let steps = 6
        let step = Int(distance) / steps * (direction == .up || direction == .left ? 1 : -1)
        for _ in 0..<steps {
            try await run.checkpoint()
            input.post(.scroll(x: isVertical ? 0 : step, y: isVertical ? step : 0, point))
            try await Task.sleep(for: pace.typing)
        }
    }

    // MARK: Keyboard

    private func type(_ text: String, into action: Action, in state: ScreenState, run: Run) async throws {
        var expected = state.focus
        if let target = action.target, let ref = target.ref {
            if let point = action.point { await pointer.show(at: point) }
            try await run.checkpoint()
            guard let now = await reader.current(target), now.isSame(as: target) else { throw ActionFailure.changed }
            // Leaving a name can make it count.
            if ref != state.focus?.ref { try await checkLine(in: state) }
            expected = try await focus(ref, target, at: action.point, run: run)
        }
        for piece in Self.pieces(of: text) {
            try await run.checkpoint()
            // The user or the page may have moved the cursor, in the worst case into a password field.
            try await checkFocus(expected, in: state, hasTyped: piece.isFirst == false, run: run)
            guard !run.isStopped else { throw CancellationError() }
            switch piece.content {
            case .text(let text): input.post(.text(text))
            case .key(let key): input.post(.key(key.code, []))
            }
            try await Task.sleep(for: pace.typing)
        }
    }

    /// Puts the cursor into the field and waits until it is there.
    private func focus(_ ref: NodeRef, _ target: ElementFacts, at point: CGPoint?, run: Run) async throws
        -> ElementFacts
    {
        func focused() async -> ElementFacts? {
            guard let focus = await reader.currentFocus(), let facts = focus.facts, let current = facts.ref else {
                return nil
            }
            return await reader.isInside(current, ref) ? facts : nil
        }
        if let facts = await focused() { return facts }
        for attempt in 0..<2 {
            if attempt == 0 {
                guard await reader.focus(ref) else { continue }
            } else {
                guard let point, await reader.isReachable(ref, at: point) else { break }
                try await run.checkpoint()
                let before = input.pointer
                input.post(.click(.left, point, count: 1))
                input.post(.movePointer(before))
                await reader.hasClicked(ref)
            }
            let deadline = ContinuousClock.now + pace.focus
            while .now < deadline {
                if let facts = await focused() { return facts }
                try await Task.sleep(for: pace.poll)
            }
        }
        throw ActionFailure(text: "Not done: the text field did not take the cursor.")
    }

    private func checkFocus(_ expected: ElementFacts?, in state: ScreenState, hasTyped: Bool, run: Run) async throws {
        try await waitForKeyboard(hasTyped: hasTyped, run: run)
        var changed = ActionFailure.changed
        if hasTyped {
            changed = ActionFailure(text: "Stopped in the middle: the cursor moved elsewhere.", isPartial: true)
        }
        guard let now = await reader.currentFocus(), now.process == state.app?.process, now.facts?.ref == expected?.ref
        else { throw changed }
        if now.facts?.isSecret == true || now.isSecure && now.facts?.isTextEntry != true { throw changed }
    }

    /// Keys go to the window with the keyboard, not to the app in front. In Gallium's own field they would become a
    /// request of the user. Waits until the user has finished, but then never goes on: what was judged and agreed to
    /// may be long out of date.
    private func waitForKeyboard(hasTyped: Bool, run: Run) async throws {
        guard await apps.hasOwnKeyboard() else { return }
        let deadline = ContinuousClock.now + pace.ownKeyboard
        while .now < deadline, await apps.hasOwnKeyboard() {
            try await Task.sleep(for: pace.poll)
            try await run.checkpoint()
        }
        guard hasTyped else { throw ActionFailure.changed }
        throw ActionFailure(
            text: "Stopped in the middle: the user was typing to Gallium. Look at what is there.", isPartial: true)
    }

    private func press(_ keys: KeyCombo, in state: ScreenState, run: Run) async throws {
        var modifiers = keys.modifiers
        let code: CGKeyCode
        switch keys.key {
        case .named(let key): code = key.code
        case .character(let character):
            guard let key = await input.key(for: character) else {
                throw ActionFailure(text: "This key does not exist on the keyboard layout.")
            }
            code = key.code
            if key.needsShift { modifiers.insert(.shift) }
        }
        try await checkFocus(state.focus, in: state, hasTyped: false, run: run)
        if keys.key == .named(.return) || keys.key == .named(.space) {
            guard let focus = await reader.currentFocus()?.facts ?? Optional(ElementFacts()),
                state.focus.map(focus.isSame) ?? (focus.ref == nil),
                same(await reader.currentDefaultButton(), state.defaultButton)
            else { throw ActionFailure.changed }
        }
        try await checkLine(in: state)
        try await run.checkpoint()
        input.post(.key(code, modifiers))
    }

    /// The name or address with the cursor in it was judged and may take effect now, so it must still be the same.
    private func checkLine(in state: ScreenState) async throws {
        guard let line = state.focus, line.isLine else { return }
        guard let now = await reader.currentFocus()?.facts, now.ref == line.ref, now.value == line.value else {
            throw ActionFailure.changed
        }
    }

    private func same(_ now: ElementFacts?, _ before: ElementFacts?) -> Bool {
        guard let now, let before else { return now == nil && before == nil }
        return now.isSame(as: before)
    }

    struct Piece: Equatable {
        enum Content: Equatable {
            case text(String)
            case key(KeyCombo.Named)
        }
        let content: Content
        let isFirst: Bool
    }

    /// Short pieces with whole characters; line breaks and tabs as real keys.
    static func pieces(of text: String) -> [Piece] {
        var contents: [Piece.Content] = []
        var current = ""
        func finish() {
            if !current.isEmpty { contents.append(.text(current)) }
            current = ""
        }
        for character in text {
            switch character {
            case "\n", "\r", "\r\n", "\u{2028}", "\u{2029}", "\u{85}", "\u{B}", "\u{C}":
                finish()
                contents.append(.key(.return))
            case "\t":
                finish()
                contents.append(.key(.tab))
            default:
                // An event holds about 20 UTF-16 units.
                if !current.isEmpty, current.utf16.count + character.utf16.count > 16 { finish() }
                current.append(character)
            }
        }
        finish()
        return contents.enumerated().map { Piece(content: $1, isFirst: $0 == 0) }
    }
}

extension Action {
    /// Looks up everything the call refers to. Throws if it cannot be done on this screen.
    static func resolve(
        _ call: ToolCall, in state: ScreenState, reader: LiveScreenReader, apps: any AppControlling
    ) async throws(ActionFailure) -> Action {
        var action = Action(call)
        let target: ScreenTarget?
        switch call {
        case .look, .ask, .plan, .openURL: return action
        case .openApp(let name), .quitApp(let name):
            // Which browser to quit is not the default one, but the one that is open. The model sees which.
            let defaults = if case .openApp = call { await apps.defaults() } else { [AppKind: String]() }
            action.app = await apps.installed().named(name, defaults: defaults)
            // The gate still judges the name, so that a terminal is refused and not just "not found".
            return action
        case .press(let keys):
            guard let combo = KeyCombo(keys) else {
                throw ActionFailure(text: "Unknown key. Use for example cmd+n, shift+tab or return.")
            }
            action.keys = combo
            return action
        case .click(let where_, _): target = where_
        case .type(_, let where_): target = where_
        case .scroll(_, let where_): target = where_
        }
        switch target {
        case nil: break
        case .element(let id):
            guard let facts = state.elements[id] else {
                throw ActionFailure(text: "There is no element \(id.prefix(20)) on the screen now. Look again.")
            }
            action.target = facts
            let middle = CGPoint(x: facts.frame.midX, y: facts.frame.midY)
            action.point = middle
            if case .click(_, let kind) = call,
                kind != .single || !ElementFacts.pressableRoles.contains(facts.role)
            {
                action.hit = await reader.hit(on: facts, at: middle)
            }
        case .point(let pixel):
            guard let point = state.point(pixel) else {
                throw ActionFailure(text: "This point is outside the screenshot.")
            }
            action.point = point
            action.target = await reader.target(at: point)?.facts
            action.target?.isFromPoint = true
            if action.target?.label.isEmpty == true,
                let known = state.elements.values.first(where: { $0.ref == action.target?.ref && $0.isLabelBorrowed })
            {
                action.target?.label = known.label
                action.target?.isNamed = known.isNamed
                action.target?.isLabelBorrowed = true
            }
        }
        return action
    }
}
