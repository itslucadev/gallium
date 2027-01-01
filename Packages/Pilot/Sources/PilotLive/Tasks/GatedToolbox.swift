import Core
import Foundation
import Pilot
import Synchronization

/// What a tool call did, before it is put into words for a model.
struct Outcome: Sendable {
    enum Effect: Sendable, Equatable {
        /// The screen is different now.
        case changed
        /// Done, but nothing visible happened.
        case unchanged
        case failed, refused
        /// Looked or asked.
        case none
    }

    var effect: Effect
    var text: String
    var screen: ScreenState?
    /// Ends the whole task, for example a missing permission.
    var problem: Problem?
}

/// The only way from a tool call to the screen: look up, judge, ask, check again, act, look again. One at a time.
final class GatedToolbox: Sendable {
    struct Limits: Sendable {
        var confirmation = Duration.seconds(60)
        var question = Duration.seconds(300)
        var login = Duration.seconds(600)
        var judge = Duration.milliseconds(1200)
        var poll = Duration.milliseconds(120)
        /// How long an action may take to show an effect.
        var effect = Duration.milliseconds(900)
        /// How old the first screen of a request may be. It was read while the user finished the sentence, and every
        /// action looks again before it does anything.
        var recentLook = Duration.milliseconds(1500)
        var settling = Duration.milliseconds(2500)
        var loginPoll = Duration.seconds(1)
    }

    let reader: LiveScreenReader
    private let executor: LiveActionExecutor
    private let apps: any AppControlling
    private let contact: any UserContact
    private let judge: RiskJudge?
    private let orderJudge: OrderJudge?
    /// Read for every step, so that a change counts at once.
    private let mode: @Sendable () -> ConfirmationMode
    private let gate = RuleGate()
    private let limits: Limits
    /// Gallium's own bundle identifier. Its windows are off limits, above all the one that asks for a yes.
    private let ownApp: String?
    private let turnstile = Turnstile()
    /// The last look, until something is done.
    private let recent = Mutex<(state: ScreenState, began: ContinuousClock.Instant)?>(nil)
    /// What was typed lately, per process.
    private let typed = Mutex<[pid_t: String]>([:])

    init(
        reader: LiveScreenReader, executor: LiveActionExecutor, apps: any AppControlling, contact: any UserContact,
        judge: RiskJudge?, orderJudge: OrderJudge? = nil, mode: @escaping @Sendable () -> ConfirmationMode = { .ask },
        ownApp: String?, limits: Limits = Limits()
    ) {
        self.reader = reader
        self.executor = executor
        self.apps = apps
        self.contact = contact
        self.judge = judge
        self.orderJudge = orderJudge
        self.mode = mode
        self.ownApp = ownApp
        self.limits = limits
    }

    /// The screen as it was a moment ago, or a new look. For the first message of a request.
    /// - Parameter mayHaveClicked: Whether the user may have changed something without a trace since a moment.
    func firstLook(in run: Run, mayHaveClicked: (ContinuousClock.Instant) -> Bool) async -> Outcome {
        await turnstile.enter()
        let known = recent.withLock { $0 }
        turnstile.leave()
        if let known, .now - known.began < limits.recentLook, !run.isStopped, !mayHaveClicked(known.began) {
            run.visit(known.state)
            return Outcome(effect: .none, text: "", screen: known.state)
        }
        return await perform(.look, in: run, shown: nil)
    }

    /// Runs one call. `shown` is the screen the call was decided on.
    func perform(_ call: ToolCall, in run: Run, shown: ScreenState?) async -> Outcome {
        await turnstile.enter()
        defer { turnstile.leave() }
        do {
            try await run.checkpoint()
            switch call {
            case .look:
                let screen = try await lookAgain(run)
                run.visit(screen)
                return Outcome(effect: .none, text: "", screen: screen)
            case .ask(let question):
                _ = try await run.clear(for: .consent)
                let answer = await waitForUser(in: run, atMost: limits.question) { [contact] in
                    await contact.ask(question)
                }
                try await run.checkpoint()
                guard let answer else {
                    return Outcome(effect: .refused, text: "The user gave no answer. Do not guess.")
                }
                // From here on the task may follow what somebody else said.
                run.lowerTrust(to: answer.trust)
                return Outcome(effect: .none, text: "The user answered: \(answer.text)")
            case .plan:
                return Outcome(effect: .none, text: "The user sees it.")
            default:
                return try await act(call, in: run, shown: shown)
            }
        } catch let failure as ActionFailure {
            return Outcome(effect: .failed, text: failure.text, screen: try? await lookAgain(run))
        } catch let problem as Problem {
            return Outcome(effect: .failed, text: "Not possible right now.", problem: problem)
        } catch is CancellationError {
            return Outcome(effect: .refused, text: "Stopped by the user.")
        } catch {
            return Outcome(effect: .failed, text: "Not possible right now.")
        }
    }

    private func act(_ call: ToolCall, in run: Run, shown: ScreenState?) async throws -> Outcome {
        recent.withLock { $0 = nil }
        // The model has decided on this screen. If it still looks like that, so does the question.
        let early = judgeEarly(call, in: run, shown: shown)
        defer { early?.answer.cancel() }
        var (action, state) = try await prepare(call, in: run, shown: shown)
        if case .type(_, let target) = call, let line = gate.addressLine(action, in: state) {
            let typed = try await act(.type(line, into: target), in: run, shown: shown)
            guard [.changed, .unchanged].contains(typed.effect), let screen = typed.screen else { return typed }
            // The user may have gone elsewhere meanwhile, and there Return could do anything.
            guard screen.window == state.window, gate.returnOpensAddress(in: screen) else {
                throw ActionFailure(
                    text: "The text was typed, but Return was not pressed: the cursor is elsewhere now.",
                    isPartial: true)
            }
            return try await act(.press("return"), in: run, shown: screen)
        }
        try requireNoClick(call, run)
        if gate.typesShortcuts(action, in: state) {
            throw ActionFailure(
                text: "Not done: the cursor is in no text field, so the letters would be shortcuts. Name the element.")
        }
        var verdict = gate.verdict(for: action, in: state)
        // Settings are for the user's own requests. For anybody else every risky step needs a yes.
        let mode = run.trust == .trusted ? mode() : .ask
        // Without questions there is no use in looking for reasons to ask.
        if mode != .full, case .allow = verdict, let kind = caution(run, call: call, action: action, state: state) {
            verdict = .confirm(confirmation(kind, action, state))
        }
        let refusals = refusalKeys(action, in: state)
        if case .deny = verdict {} else if run.wasRefused(refusals) { return Self.refused }
        var hasWaited = false
        // The pointer went to a step that turned out to need a yes.
        var isAhead = false
        if mode != .full, case .allow = verdict, let judge, !gate.isHarmlessStep(action, in: state) {
            let (view, next) = (state.view, action)
            let start = ContinuousClock.now
            // Leaving this block ends the wait for the pointer, so nothing of it outlives the step.
            async let flight: Void = showWay(next, in: run)
            let known = early.flatMap { $0.view.shows(sameAs: view) ? $0.answer : nil }
            let answer: Confirmation.Kind?? = await run.wait(atMost: limits.judge) {
                if let known { return await known.value }
                do { return .some(try await judge(call, view)) } catch { return nil }
            }
            // An answer that was there already took no time in which anything could change.
            if .now - start > .milliseconds(5) { hasWaited = true }
            PilotTiming.judge.took(since: start)
            try await run.checkpoint()
            // Only what cannot be taken back is worth a question. Closing loses nothing, since the app asks itself, and
            // that nobody knows what a step does is no reason.
            if let kind = answer ?? nil, kind != .close, kind != .other {
                verdict = .confirm(confirmation(kind, action, state))
                if case .click = call { isAhead = true }
            } else {
                await flight
            }
        }

        var agreed: Confirmation?
        switch verdict {
        case .allow: break
        case .deny(.password):
            if case .openApp = call {
                return Outcome(effect: .refused, text: "Refused: Gallium does not open apps that hold passwords.")
            }
            _ = try await run.clear(for: .consent)
            return await handOver(in: run, state: state)
        case .deny(.dangerousCommand):
            return Outcome(
                effect: .refused,
                text: "Refused: Gallium never opens or uses anything that runs commands. Do not try another way.")
        case .confirm(let confirmation):
            let question = "\(confirmation.app ?? "")|\(confirmation.target)"
            guard !run.wasRefused([question]) else {
                if isAhead { await executor.pointer.hide() }
                return Self.refused
            }
            if try await run.clear(for: .consent) { hasWaited = true }
            if mode == .full {
                agreed = confirmation
                break
            }
            hasWaited = true
            if mode == .auto, await isOrdered(action, confirmation.kind, in: run, state: state) {
                agreed = confirmation
                break
            }
            try await run.checkpoint()
            let isAgreed =
                await waitForUser(in: run, atMost: limits.confirmation) { [contact] in
                    await contact.confirm(confirmation)
                } ?? false
            try await run.checkpoint()
            // The click on yes. What else may have changed is compared below.
            run.forgetClicks()
            guard isAgreed else {
                run.remember(refusal: refusals + [question])
                // It must not linger over what the user does not want.
                if isAhead { await executor.pointer.hide() }
                return Self.refused
            }
            agreed = confirmation
        }

        // Returns at once if the pointer is there already.
        await showWay(action, in: run)
        if try await run.clear(for: .act) { hasWaited = true }
        switch call {
        // Before the last checks, since what these hit depends on the cursor and the selection.
        case .press, .type: if try await executor.waitForMouse(run) { hasWaited = true }
        default: break
        }
        // While the user or the judge was thinking, the screen may have become another one.
        if hasWaited {
            try await run.checkpoint()
            let (newAction, newState) = try await prepare(call, in: run, shown: state, chosen: action.target)
            try requireSame(newAction, newState, as: action, state)
            switch gate.verdict(for: newAction, in: newState) {
            case .allow: break
            case .confirm(let new):
                guard let agreed, new.kind == agreed.kind, new.target == agreed.target, new.app == agreed.app else {
                    throw ActionFailure.changed
                }
            case .deny: throw ActionFailure.changed
            }
            (action, state) = (newAction, newState)
        }

        try requireNoClick(call, run)
        state.imprint = shown?.imprint
        var start = ContinuousClock.now
        do {
            try await executor.perform(ApprovedCall(call), action, in: state, run: run)
        } catch let failure as ActionFailure where failure.isPartial {
            remember(action, state)
            throw failure
        }
        PilotTiming.perform.took(since: start)
        remember(action, state)
        if let address = gate.writtenAddress(action, in: state) { run.opened(address, isAgreed: agreed != nil) }
        start = .now
        let (after, isChanged) = try await settle(from: state, after: action, run: run)
        PilotTiming.settle.took(since: start)
        switch call {
        case .openApp, .quitApp: return Outcome(effect: .changed, text: "Done.", screen: after)
        default: break
        }
        return isChanged
            ? Outcome(effect: .changed, text: "Done. The screen changed.", screen: after)
            : Outcome(
                effect: .unchanged,
                text: "Done, but nothing visible changed. Check whether it worked, and try another way if not.",
                screen: after)
    }

    /// The way to a click can be shown before it is allowed: Gallium's own pointer touches nothing.
    private func showWay(_ action: Action, in run: Run) async {
        guard case .click = action.call, let point = action.point, !run.isStopped else { return }
        await executor.pointer.show(at: point)
        // Whoever stopped the run may have put the pointer away before it appeared.
        if run.isStopped { await executor.pointer.hide() }
    }

    /// Asks the judge while the screen is being read, which takes long in a large window.
    private func judgeEarly(
        _ call: ToolCall, in run: Run, shown: ScreenState?
    ) -> (view: ScreenView, answer: Task<Confirmation.Kind??, Never>)? {
        guard let judge, let shown, mode() != .full else { return nil }
        // Everything else is harmless anyway or needs more than the last screen to tell.
        guard case .click(.element(let id), _) = call, let target = shown.elements[id] else { return nil }
        var action = Action(call)
        action.target = target
        guard gate.verdict(for: action, in: shown) == .allow, !gate.isHarmlessStep(action, in: shown),
            !run.wasRefused(refusalKeys(action, in: shown))
        else { return nil }
        let view = shown.view
        return (
            view,
            Task { do { return .some(try await judge(call, view)) } catch { return nil } }
        )
    }

    // MARK: Looking up

    /// `chosen` is the target the user has just agreed to.
    private func prepare(
        _ call: ToolCall, in run: Run, shown: ScreenState?, chosen: ElementFacts? = nil
    ) async throws -> (Action, ScreenState) {
        var state = try await isSureWithoutReading(call) ? reader.glance() : reader.observe(withImage: false)
        // The menu closed when the user clicked on yes. Its item still exists and can be pressed.
        if case .click(.element(let id), .single) = call, let chosen, chosen.role == "AXMenuItem",
            state.elements[id] == nil, await reader.current(chosen)?.isSame(as: chosen) == true
        {
            state.elements[id] = chosen
        }
        run.visit(state)
        switch call {
        case .openApp, .openURL, .quitApp: break
        default:
            guard let shown else { throw ActionFailure(text: "Not done: look at the screen first.") }
            guard shown.app?.process == state.app?.process else { throw ActionFailure.changed }
        }
        var action = try await Action.resolve(call, in: state, reader: reader, apps: apps)
        if let process = state.app?.process { action.typedBefore = typed.withLock { $0[process] ?? "" } }
        action.trail = run.trail
        if let shown { try requireDecidedTarget(action, shown: shown, state: state) }

        if let ownApp {
            var apps = [action.target?.app, action.app?.bundleIdentifier]
            switch call {
            case .openApp, .openURL, .quitApp: break
            default: apps.append(state.app?.bundleIdentifier)
            }
            if apps.contains(ownApp) {
                throw ActionFailure(
                    text: "Not done: this belongs to Gallium itself. To use another app, open it first.")
            }
        }
        switch call {
        case .openApp, .quitApp:
            guard action.app == nil, gate.verdict(for: action, in: state) == .allow else { break }
            throw ActionFailure(text: "There is no app with exactly this name, or more than one. Try its full name.")
        default: break
        }
        return (action, state)
    }

    /// Opening an app depends on nothing in the window in front, except in Finder, where leaving a name completes it.
    private func isSureWithoutReading(_ call: ToolCall) async -> Bool {
        guard case .openApp = call else { return false }
        return await apps.frontmost().map { $0.bundleIdentifier?.lowercased() != KnownApps.finder } ?? false
    }

    /// The model decided on `shown`. If that spot or window means something else now, it must decide again.
    private func requireDecidedTarget(_ action: Action, shown: ScreenState, state: ScreenState) throws {
        switch action.call {
        case .look, .ask, .plan, .openApp, .openURL, .quitApp: return
        case .press, .type(_, into: nil):
            guard shown.window == state.window, hasSameCursor(shown, state, for: action) else {
                throw ActionFailure.changed
            }
        case .click(.element(let id), _), .type(_, into: .element(let id)?), .scroll(_, at: .element(let id)?):
            guard let before = shown.elements[id], let now = action.target, before.role == now.role,
                before.isTextEntry || before.label == now.label
            else { throw ActionFailure.changed }
        case .click(.point, _), .type(_, into: .point?):
            guard shown.window == state.window, let point = action.point else { throw ActionFailure.changed }
            let controls = shown.elements.values.filter {
                $0.frame.contains(point) && ElementFacts.pressableRoles.contains($0.role)
            }
            guard controls.isEmpty || controls.contains(where: { $0.ref == action.target?.ref }) else {
                throw ActionFailure.changed
            }
        case .scroll: return
        }
    }

    private func requireSame(
        _ action: Action, _ state: ScreenState, as before: Action, _ stateBefore: ScreenState
    ) throws {
        let isSameTarget =
            switch (action.target, before.target) {
            case (nil, nil): true
            case (let now?, let then?): now.isSame(as: then)
            default: false
            }
        guard isSameTarget, action.hit?.ref == before.hit?.ref,
            action.hit.map({ $0.isSame(as: before.hit ?? $0) }) != false,
            action.app == before.app, state.app?.process == stateBefore.app?.process
        else {
            throw ActionFailure.changed
        }
        switch action.call {
        case .type(_, into: nil), .press:
            guard hasSameCursor(stateBefore, state, for: action) else { throw ActionFailure.changed }
        default: break
        }
    }

    private func hasSameCursor(_ before: ScreenState, _ now: ScreenState, for action: Action) -> Bool {
        let isLine =
            switch action.call {
            case .type: true
            case .press: action.keys == KeyCombo([], .named(.return))
            default: false
            }
        return now.hasSameCursor(as: before, opensAddress: isLine && gate.returnOpensAddress(in: now))
    }

    /// Keys go to whatever has the cursor or is selected. After a click of the user the model must decide again.
    private func requireNoClick(_ call: ToolCall, _ run: Run) throws {
        switch call {
        case .press, .type(_, into: nil): if run.hasUserClicked { throw ActionFailure.changed }
        default: break
        }
    }

    /// The screen that the next step is decided on.
    private func lookAgain(_ run: Run) async throws -> ScreenState {
        run.forgetClicks()
        let began = ContinuousClock.now
        let state = try await reader.observe(withImage: true)
        recent.withLock { $0 = (state, began) }
        return state
    }

    // MARK: Asking

    private static let refused = Outcome(
        effect: .refused, text: "The user did not agree. Do not try it again or in another way.")

    /// Names an action by app, target and call. Return and Space also count as a click on what they press.
    private func refusalKeys(_ action: Action, in state: ScreenState) -> [String] {
        let app = action.target?.app ?? state.app?.bundleIdentifier ?? ""
        func spot(_ facts: ElementFacts?) -> String {
            guard let facts else {
                return action.point.map { "\(Int($0.x / 10)),\(Int($0.y / 10))" } ?? "nothing"
            }
            return facts.isNamed ? facts.label : "\(facts.label)#\(facts.ref?.hashValue ?? 0)"
        }
        switch action.call {
        case .look, .ask, .plan, .scroll: return []
        case .openApp(let name): return ["open|\(action.app?.bundleIdentifier ?? name)"]
        case .quitApp(let name): return ["quit|\(action.app?.bundleIdentifier ?? name)"]
        case .openURL(let url): return ["open|\(url.absoluteString)"]
        case .click: return ["click|\(app)|\(spot(action.target))"]
        case .type(let text, _): return ["type|\(app)|\(spot(action.target ?? state.focus))|\(text)"]
        case .press(let text):
            let pressed: [ElementFacts?] =
                switch action.keys?.key {
                case .named(.return), .named(.space):
                    state.hasOpenMenu
                        ? [state.selectedMenuItem]
                        : [action.keys?.key == .named(.return) ? state.defaultButton : nil, state.focus]
                default: []
                }
            let places = pressed.compactMap(\.self)
            let spots = places.isEmpty ? [spot(state.focus)] : places.map { spot($0) }
            let keys = action.keys?.symbols ?? text
            return ["press|\(app)|\(keys)|\(spots.joined(separator: "|"))"]
                + places.filter { ElementFacts.pressableRoles.contains($0.role) }.map { "click|\(app)|\(spot($0))" }
        }
    }

    private func caution(_ run: Run, call: ToolCall, action: Action, state: ScreenState) -> Confirmation.Kind? {
        // In a longer task the risky step itself is asked about, and not the way there.
        // That something about it seemed risky is no reason either: the judge looks at the step.
        guard case .mustConfirm(let kind) = run.caution, kind != .other, run.isSingleCall else { return nil }
        return gate.isHarmlessStep(action, in: state) ? nil : kind
    }

    /// Whether the user's own words order this step, so that asking again would only be in the way. Money is never
    /// spent like that, whatever the button says, and no answer means no.
    private func isOrdered(
        _ action: Action, _ kind: Confirmation.Kind, in run: Run, state: ScreenState
    ) async -> Bool {
        guard let judge, let orderJudge, kind != .buy, kind != .pay, !run.order.isEmpty, run.trust == .trusted,
            !gate.mayCostMoney(action, kind, in: state)
        else { return false }
        let (call, view, order) = (action.call, state.view, run.order)
        return await run.wait(atMost: limits.judge) {
            async let risk = judge(call, view)
            async let isOrdered = orderJudge(call, view, kind, order)
            guard let answers = try? await (risk, isOrdered) else { return false }
            return answers.1 && answers.0 != .buy && answers.0 != .pay
        } ?? false
    }

    /// Names the action as exactly as the gate would.
    private func confirmation(_ kind: Confirmation.Kind, _ action: Action, _ state: ScreenState) -> Confirmation {
        let target =
            switch action.call {
            case .openApp(let name), .quitApp(let name): action.app?.names.first ?? name
            case .openURL(let url): url.absoluteString
            case .press(let keys):
                action.keys.map { keys in
                    state.shortcuts[keys].map { "\(keys.symbols) (\($0))" } ?? keys.symbols
                } ?? keys
            case .type(let text, _): text
            default: action.target.map { $0.label.isEmpty ? Words.unnamed : $0.label } ?? Words.unknownSpot
            }
        return Confirmation(
            kind: kind, target: ElementReader.clean(target, limit: 1800), app: action.target?.app ?? state.view.frontApp
        )
    }

    /// The pointer rests meanwhile: it is the user's turn.
    private func waitForUser<T: Sendable>(
        in run: Run, atMost limit: Duration, _ operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        await executor.pointer.think(false)
        let answer = await run.wait(atMost: limit, operation)
        await executor.pointer.think(!run.isStopped)
        return answer
    }

    /// Waits until the user has signed in: told by an answer, or seen by the password field being gone.
    private func handOver(in run: Run, state: ScreenState) async -> Outcome {
        let canSeeLogin = asksForSecret(state)
        let isSignedIn = await waitForUser(in: run, atMost: limits.login) { [contact, limits] () -> Bool? in
            // Not a task group: the question may stay open although the login is done.
            let (answers, continuation) = AsyncStream<Bool>.makeStream()
            let question = Task {
                let answer = await contact.ask(Words.handOver)
                if let answer { run.lowerTrust(to: answer.trust) }
                continuation.yield(answer != nil)
            }
            let look = Task {
                var timesGone = 0
                while canSeeLogin, timesGone < 2 {
                    try await Task.sleep(for: limits.loginPoll)
                    guard let now = try? await self.reader.observe(withImage: false) else { continue }
                    timesGone = self.asksForSecret(now) ? 0 : timesGone + 1
                }
                if canSeeLogin { continuation.yield(true) }
            }
            defer {
                question.cancel()
                look.cancel()
            }
            for await answer in answers { return answer }
            return nil
        }
        if isSignedIn == true {
            return Outcome(
                effect: .none, text: "Gallium never types passwords. The user took care of the login. Continue.",
                screen: try? await lookAgain(run))
        }
        return Outcome(
            effect: .refused, text: "Gallium never types passwords, and the user did not sign in. Stop and say so.")
    }

    private func asksForSecret(_ state: ScreenState) -> Bool {
        state.focus?.isSecret == true || state.elements.values.contains(where: \.isSecret)
            || KnownApps.contains(KnownApps.secrets, state.app?.bundleIdentifier)
    }

    // MARK: Afterwards

    private func remember(_ action: Action, _ state: ScreenState) {
        guard let process = state.app?.process else { return }
        typed.withLock { typed in
            var text = typed[process] ?? ""
            switch action.call {
            case .type(let new, _): text += new
            case .press:
                switch action.keys?.key {
                case .named(.return): text += "\n"
                case .named(.space): text += " "
                case .named(.delete): text = String(text.dropLast())
                case .character(let key) where action.keys?.modifiers.isSubset(of: .shift) == true: text.append(key)
                default: return
                }
            default: return
            }
            typed[process] = String(text.suffix(1000))
        }
    }

    /// Waits until the screen has reacted and come to rest.
    private func settle(
        from before: ScreenState, after action: Action, run: Run
    ) async throws -> (ScreenState, isChanged: Bool) {
        var isDone = false
        let start = ContinuousClock.now
        var last = before
        var next = start
        var began = start
        while .now - start < limits.settling {
            // Reading a large window takes longer than the pause between two looks.
            next = max(.now, next + limits.poll)
            try await Task.sleep(until: next)
            try await run.checkpoint()
            run.forgetClicks()
            began = .now
            let now = try await reader.observe(withImage: false)
            let isResting = now.looksLike(last)
            let hasReacted = !now.looksLike(before)
            last = now
            // The cursor is where it should be. There may be nothing else to see.
            isDone = action.putsCursor(in: now.focus)
            if isDone { break }
            if isResting, hasReacted || .now - start >= limits.effect { break }
        }
        var after = last
        do {
            after = try await reader.addPicture(to: last)
        } catch let error as CancellationError {
            throw error
        } catch {
            // It is done, with or without a picture. Called a failure, it would be done twice.
        }
        recent.withLock { [began] in $0 = (after, began) }
        return (after, isDone || !after.looksLike(before))
    }
}

/// Lets one caller through at a time, in order. Agents may call several tools at once.
final class Turnstile: Sendable {
    private struct State {
        var isTaken = false
        var line: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())

    func enter() async {
        await withCheckedContinuation { continuation in
            let isFree = state.withLock { state in
                if state.isTaken { state.line.append(continuation) }
                defer { state.isTaken = true }
                return !state.isTaken
            }
            if isFree { continuation.resume() }
        }
    }

    func leave() {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard !state.line.isEmpty else {
                state.isTaken = false
                return nil
            }
            return state.line.removeFirst()
        }?.resume()
    }
}
