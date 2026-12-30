import Core
import Decider
import Foundation
import LocalModel
import Synchronization

/// The decision model Jev, reached through OpenRouter. See docs/adr/0003-decision-model.md.
public final class JevDecisionModel: DecisionModel {
    private struct Memory {
        /// Hash of a key that was rejected or is used up, with the reason. A new key gets a new chance.
        var switchedOff: (key: Int, problem: Problem)?
        /// Not told to the user yet.
        var notice: Problem?
        var lastContact: ContinuousClock.Instant?
        var lastRefresh: ContinuousClock.Instant?
    }

    private static let service = "OpenRouter"
    /// The connection was still open after 100 s; before that there is no need to open it again.
    private static let connectionLasts = Duration.seconds(60)
    private static let appsLast = Duration.seconds(300)

    private let key: @Sendable () throws -> String?
    private let catalogue: AppCatalogue
    private let client: JevClient
    private let rules: DecisionRules
    private let questions: Questions
    private let phrases = PhraseBook()
    private let local: (any StepModel)?
    private let report: @Sendable (StepTiming) -> Void
    private let clock = ContinuousClock()
    private let memory = Mutex(Memory())

    /// - Parameters:
    ///   - key: Reads the OpenRouter key for every question, so that a changed key counts at once. Nil without one.
    ///   - apps: The apps the user can ask for.
    ///   - local: Proposes single steps that the decision model cannot name, such as typing.
    ///   - report: Gets the time of every step, never any content.
    public convenience init(
        key: @escaping @Sendable () throws -> String?,
        apps: @escaping @Sendable () -> [InstalledApp] = InstalledApp.all,
        local: (any StepModel)? = nil,
        report: @escaping @Sendable (StepTiming) -> Void = StepTiming.log
    ) {
        self.init(
            key: key, apps: apps, local: local, report: report, transport: HTTPTransport(), rules: DecisionRules())
    }

    init(
        key: @escaping @Sendable () throws -> String?, apps: @escaping @Sendable () -> [InstalledApp],
        local: (any StepModel)? = nil, report: @escaping @Sendable (StepTiming) -> Void, transport: any Transport,
        rules: DecisionRules
    ) {
        self.key = key
        self.local = local
        self.report = report
        self.rules = rules
        catalogue = AppCatalogue(apps)
        client = JevClient(transport: transport, rules: rules)
        questions = Questions(rules: rules)
    }

    // MARK: Requests

    public func prepare() async {
        async let apps: Void = refreshApps()
        await connect()
        await apps
    }

    public func prepare(for screen: ScreenView) async {
        guard let local else { return }
        let list = StepReader(screen).list
        if !list.isEmpty { await local.read(list) }
    }

    public func decide(_ request: DecisionRequest) async throws(CancellationError) -> Decision {
        guard !request.text.isBlank else { return .undecided(request.origin, notice: takeNotice()) }
        // At the same time as the judgement, without which it counts for nothing.
        let proposal = Task { await self.proposal(for: request) }
        defer { proposal.cancel() }
        do {
            var (answers, options, usage) = try await judge(
                request.text, lastAnswer: request.lastAnswer, screen: request.screen)
            let apps = await catalogue.apps()
            let phrase = phrases.call(for: request.text, on: request.screen, apps: apps)
            // In "open Google" and "open ChatGPT" the name is what to open and not who is spoken to.
            if phrase?.isOpening == true, !phrases.isSearch(request.text) { answers.otherAssistant = 0 }
            // The rules in code account for every word and know what the key does. To the model "undo" sounds risky
            // and "zoom in" like talk. Whether Gallium is meant stays its business.
            if phrase?.isPress == true { (answers.task, answers.risky) = (1, 0) }
            var route = withDefaultApp(
                rules.route(answers, origin: request.origin, options: options), for: request.text, apps: apps)
            // It knows only the plain click.
            if case .click(_, .single) = route.call, StepReader.wantsOtherClick(request.text) {
                if case .act = route { route = .mainModel } else { route = .askFirst(nil) }
            }
            var source = Decision.Source.model
            // The model judged addressee, task and risk but is unsure about the step. A fixed phrase leaves no doubt.
            if let phrase, phrase != route.call {
                switch route {
                case .mainModel: (route, source) = (.act(phrase), .phrases)
                case .askFirst(nil): (route, source) = (.askFirst(phrase), .phrases)
                // The model does not know websites and takes an app with a similar name instead.
                case .act(.openApp): (route, source) = (.act(phrase), .phrases)
                case .askFirst(.openApp): (route, source) = (.askFirst(phrase), .phrases)
                // It knows only a little scrolling, not the way to the end.
                case .act(.scroll) where phrase.isPress: (route, source) = (.act(phrase), .phrases)
                case .askFirst(.scroll) where phrase.isPress: (route, source) = (.askFirst(phrase), .phrases)
                default: break
                }
            }
            if route == .mainModel, phrase == nil, let step = await inTime(proposal),
                !rules.contradicts(step, answers, options: options)
            {
                (route, source) = (.act(step), .localModel)
            }
            try Task.checkCancellation()
            // Talk that is not for Gallium is no reason to keep it in memory.
            if route != .ignore, let local { Task { await local.wasNeeded() } }
            return Decision(
                route, source: source, judgements: rules.judgements(answers, options: options), notice: takeNotice(),
                usage: usage)
        } catch {
            guard !Task.isCancelled else { throw CancellationError() }
            return await decideWithoutModel(request, DecisionGap(error))
        }
    }

    /// A single step from the local model that the rules in code and the decision model agree to.
    private func proposal(for request: DecisionRequest) async -> ToolCall? {
        guard let local, let screen = request.screen else { return nil }
        let reader = StepReader(screen)
        guard !reader.list.isEmpty else { return nil }
        let start = clock.now
        let answer = await local.answer(reader.question(for: request.text), on: reader.list)
        // Without an answer it is mostly switched off, which is no news.
        guard let answer else { return nil }
        timed(.local, .decide, since: start, .answered, attempts: 1)
        guard let step = reader.step(answer, for: request.text, apps: await catalogue.apps()) else {
            return nil
        }
        let agreed: Double? = try? await ask(.confirm) { [questions] apps in
            let state = questions.state(of: step.description, for: request.text, on: screen, apps: apps)
            return (try questions.body(state: state, questions: questions.aboutStep()), ())
        } read: { reply, _ throws(MalformedReply) in
            try reply.probability("exactly")
        }
        return (agreed ?? 0) >= (step.isGerman ? rules.agreedInGermanFrom : rules.agreedFrom) ? step.call : nil
    }

    private func inTime(_ proposal: Task<ToolCall?, Never>) async -> ToolCall? {
        let timer = Task {
            try await Task.sleep(for: rules.waitForStep)
            proposal.cancel()
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await proposal.value
        } onCancel: {
            proposal.cancel()
        }
    }

    /// The model picks any browser for "I need the browser". Unless the user named that one, it is the default one.
    private func withDefaultApp(_ route: Decision.Route, for text: String, apps: [InstalledApp]) -> Decision.Route {
        func corrected(_ call: ToolCall) -> ToolCall {
            guard case .openApp(let identifier) = call, let kind = AppKind.mentioned(in: text),
                let chosen = apps.first(where: { $0.bundleIdentifier == identifier }),
                !chosen.names.contains(where: { text.localizedCaseInsensitiveContains($0) }),
                let usual = apps.first(where: { $0.kinds.contains(kind) })
            else { return call }
            return .openApp(usual.bundleIdentifier)
        }
        return switch route {
        case .act(let call): .act(corrected(call))
        case .askFirst(let call?): .askFirst(corrected(call))
        default: route
        }
    }

    public func firstStep(of text: String) async -> FirstStep? {
        phrases.firstStep(of: text, apps: await catalogue.apps())
    }

    public func isAddressed(_ text: String, context: [Message]) async throws -> Judgement<Bool> {
        rules.isAddressed(try await judge(text, lastAnswer: context.lastAnswer, screen: nil).answers)
    }

    public func kind(of request: String, context: [Message]) async throws -> Judgement<RequestKind> {
        rules.kind(try await judge(request, lastAnswer: context.lastAnswer, screen: nil).answers)
    }

    /// Nil for a risky request too: the main model and its safety gate take over.
    public func directAction(for request: String, on screen: ScreenView) async throws -> Judgement<ToolCall?> {
        let (answers, options, _) = try await judge(request, lastAnswer: nil, screen: screen)
        guard answers.risky <= rules.riskyAbove else { return Judgement(nil, confidence: answers.risky) }
        return rules.directAction(answers, options: options)
    }

    /// Fixed phrases act only on requests made on purpose, and click only after a yes, since nobody judged the risk.
    private func decideWithoutModel(_ request: DecisionRequest, _ gap: DecisionGap?) async -> Decision {
        let notice = takeNotice()
        guard request.origin != .speech else { return .undecided(request.origin, notice: notice, gap: gap) }
        let apps = await catalogue.apps()
        let start = clock.now
        let call = phrases.call(for: request.text, on: request.screen, apps: apps)
        timed(.phrases, .decide, since: start, call == nil ? .failed : .answered, attempts: 0)
        guard let call else { return .undecided(request.origin, notice: notice, gap: gap) }
        if case .click = call { return Decision(.askFirst(call), source: .phrases, notice: notice, gap: gap) }
        return Decision(.act(call), source: .phrases, notice: notice, gap: gap)
    }

    private func judge(
        _ text: String, lastAnswer: String?, screen: ScreenView?
    ) async throws -> (answers: RequestAnswers, options: RequestOptions, usage: Usage) {
        try await ask(.decide) { [questions, rules] apps in
            let options = RequestOptions(for: text, on: screen, apps: apps, rules: rules)
            let state = questions.state(
                of: text, lastAnswer: lastAnswer, screen: screen, options: options, apps: apps)
            return (try questions.body(state: state, questions: questions.aboutRequest(options)), options)
        } read: { [questions] reply, options throws(MalformedReply) in
            (try questions.requestAnswers(reply, options: options), options, reply.usage)
        }
    }

    // MARK: Screen and actions

    public func locate(_ target: String, on screen: ScreenView) async throws -> Judgement<ScreenTarget?> {
        // The list is the only source, so without controls the target is not there.
        guard !screen.controls.isEmpty else { return Judgement(nil, confidence: 1) }
        return try await ask(.locate) { [questions, rules] _ in
            let options = RequestOptions(for: target, on: screen, apps: [], rules: rules)
            var state = questions.state(of: target, lastAnswer: nil, screen: screen, options: options, apps: [])
            state = ["target": .string(target), "controls": state["controls"] ?? .array([])]
            return (try questions.body(state: state, questions: questions.aboutTarget(options)), options)
        } read: { [rules] reply, options throws(MalformedReply) in
            let listed = try reply.probability("listed")
            let choice = try reply.choice("target", from: options.controls.keys)
            let sureness = min(listed, choice.probability)
            guard sureness >= rules.targetFrom else { return Judgement(nil, confidence: 1 - sureness) }
            return Judgement(.element(choice.option), confidence: sureness)
        }
    }

    public func didWork(_ call: ToolCall, before: ScreenView, after: ScreenView) async throws -> Judgement<Bool> {
        try await didWork(call, request: nil, before: before, after: after)
    }

    public func didWork(
        _ call: ToolCall, for request: String, before: ScreenView, after: ScreenView
    ) async throws -> Judgement<Bool> {
        try await didWork(call, request: request, before: before, after: after)
    }

    private func didWork(
        _ call: ToolCall, request: String?, before: ScreenView, after: ScreenView
    ) async throws -> Judgement<Bool> {
        switch call {
        case .look, .ask, .plan:
            return Judgement(true, confidence: 1)
        // It was seen to end.
        case .quitApp: return Judgement(true, confidence: 1)
        case .openApp(let app):
            let apps = await catalogue.apps()
            let isInFront = apps.contains {
                $0.bundleIdentifier == after.frontApp
                    && (($0.names + [$0.bundleIdentifier]).contains(app)
                        || AppKind(named: app).map($0.kinds.contains) == true)
            }
            return Judgement(isInFront || after.frontApp == app, confidence: 1)
        case .scroll:
            // Something moved or came into view. Without elements nobody can tell, so it is not confirmed.
            let isKnown = !before.elements.isEmpty && !after.elements.isEmpty
            return Judgement(isKnown && before.elements != after.elements, confidence: isKnown ? 1 : 0)
        // The label of a field holds what is in it, which the model does not get to see.
        case .type(let text, into: .element(let id)?) where after.field(id)?.holds(text) == true:
            return Judgement(true, confidence: 1)
        case .openURL(let url) where url.isNamed(in: after.windowTitle): return Judgement(true, confidence: 1)
        // The click was for the cursor, and it is there.
        case .click(.element(let id), .single) where after.cursor == id: return Judgement(true, confidence: 1)
        case .click, .type, .press, .openURL:
            // Without a name for the target there is nothing to compare, so it is not confirmed.
            guard let step = questions.step(call, on: before) else { return Judgement(false, confidence: 0) }
            return try await ask(.check) { [questions] apps in
                let state = questions.state(of: step, for: request, before: before, after: after, apps: apps)
                return (try questions.body(state: state, questions: questions.aboutResult()), ())
            } read: { [rules] reply, _ throws(MalformedReply) in
                Judgement(try reply.probability("worked"), atLeast: rules.workedFrom)
            }
        }
    }

    public func risk(of call: ToolCall, on screen: ScreenView) async throws -> Judgement<Confirmation.Kind?> {
        switch call {
        case .look, .ask, .plan, .scroll, .openApp, .quitApp:
            return Judgement(nil, confidence: 1)
        case .click, .type, .press, .openURL:
            // Nobody knows what is there, so there is no answer.
            guard let step = questions.step(call, on: screen) else { return Judgement(nil, confidence: 0) }
            return try await ask(.risk) { [questions] apps in
                let state = questions.state(of: step, on: screen, apps: apps)
                return (try questions.body(state: state, questions: questions.aboutRisk()), ())
            } read: { [rules] reply, _ throws(MalformedReply) in
                let risky = try reply.probability("risky")
                let kind = try reply.choice("kind", from: Confirmation.Kind.allCases.map(\.rawValue))
                guard risky > rules.riskyStepAbove else { return Judgement(nil, confidence: 1 - risky) }
                return Judgement(Confirmation.Kind(rawValue: kind.option) ?? .other, confidence: risky)
            }
        }
    }

    public func isOrdered(
        _ call: ToolCall, _ kind: Confirmation.Kind, by request: String, on screen: ScreenView
    ) async throws -> Judgement<Bool> {
        // The model does not get to see everything. What it cannot know, it must not approve.
        guard !request.isBlank, !questions.hidesPart(of: call, on: screen), let step = questions.step(call, on: screen)
        else {
            return Judgement(false, confidence: 1)
        }
        return try await ask(.risk) { [questions] apps in
            let state = questions.state(
                of: step, kind, orderedBy: request, on: screen, apps: apps)
            return (try questions.body(state: state, questions: questions.aboutOrder()), ())
        } read: { [rules] reply, _ throws(MalformedReply) in
            Judgement(try reply.probability("ordered"), atLeast: rules.orderedFrom)
        }
    }

    // MARK: Asking

    /// Builds a question, asks it and reads the reply. Throws a `Problem` if there is no usable answer.
    private func ask<Context, Answer>(
        _ purpose: StepTiming.Purpose,
        build: ([InstalledApp]) throws -> (Data, Context),
        read: (Reply, Context) throws(MalformedReply) -> Answer
    ) async throws -> Answer {
        let key = try usableKey()
        var start = clock.now
        let (body, context) = try build(await catalogue.apps())
        timed(.build, purpose, since: start, .answered, attempts: 0)

        start = clock.now
        let outcome = await client.ask(body, key: key)
        do {
            let reply = try outcome.result.get()
            let answer = try read(reply, context)
            memory.withLock { $0.lastContact = clock.now }
            timed(.ask, purpose, since: start, .answered, attempts: outcome.attempts)
            return answer
        } catch {
            let failure = error as? JevClient.Failure ?? .malformed
            let ending: StepTiming.Outcome = Task.isCancelled ? .cancelled : .init(failure)
            timed(.ask, purpose, since: start, ending, attempts: outcome.attempts)
            try Task.checkCancellation()
            throw remember(failure, key: key)
        }
    }

    private func usableKey() throws(Problem) -> String {
        let stored: String?
        // Not the same as having no key: without one, the rules in code decide about risk alone.
        do { stored = try key() } catch { throw .unexpected(detail: "key not readable") }
        guard let key = stored, !key.isBlank else { throw .notSignedIn(service: Self.service) }
        if let off = memory.withLock({ $0.switchedOff }), off.key == key.hashValue { throw off.problem }
        return key
    }

    /// Switches the model off if the key is of no use any more.
    private func remember(_ failure: JevClient.Failure, key: String) -> Problem {
        let problem: Problem =
            switch failure {
            case .rejectedKey: .invalidKey(service: Self.service)
            case .usedUp: .usageLimit(service: Self.service)
            case .offline: .offline
            case .tooSlow, .failed, .malformed: .unavailable(service: Self.service)
            }
        guard failure.isFinal else { return problem }
        memory.withLock {
            // Two questions can fail at the same time; the user hears of it once.
            guard $0.switchedOff?.key != key.hashValue else { return }
            $0.switchedOff = (key.hashValue, problem)
            $0.notice = problem
        }
        return problem
    }

    private func takeNotice() -> Problem? {
        memory.withLock {
            defer { $0.notice = nil }
            return $0.notice
        }
    }

    // MARK: Getting ready

    private func connect() async {
        let start = clock.now
        guard let key = try? usableKey(),
            memory.withLock({ $0.lastContact.map { start - $0 > Self.connectionLasts } ?? true })
        else { return }
        let isOpen = await client.connect(key: key)
        if isOpen { memory.withLock { $0.lastContact = clock.now } }
        timed(.connect, .prepare, since: start, isOpen ? .answered : .failed, attempts: 1)
    }

    private func refreshApps() async {
        let now = clock.now
        let isDue = memory.withLock {
            guard $0.lastRefresh.map({ now - $0 > Self.appsLast }) ?? true else { return false }
            $0.lastRefresh = now
            return true
        }
        if isDue { await catalogue.refresh() }
    }

    private func timed(
        _ step: StepTiming.Step, _ purpose: StepTiming.Purpose, since start: ContinuousClock.Instant,
        _ outcome: StepTiming.Outcome, attempts: Int
    ) {
        report(
            StepTiming(
                step: step, purpose: purpose, duration: clock.now - start, outcome: outcome, attempts: attempts))
    }
}

extension Decision.Route {
    fileprivate var call: ToolCall? {
        switch self {
        case .act(let call): call
        case .askFirst(let call): call
        case .ignore, .chat, .mainModel: nil
        }
    }
}

extension ToolCall {
    fileprivate var isOpening: Bool {
        switch self {
        case .openApp, .openURL: true
        default: false
        }
    }
}

extension ToolCall {
    fileprivate var isPress: Bool { if case .press = self { true } else { false } }
}

extension ScreenView {
    fileprivate func field(_ id: String) -> ScreenElement? { elements.first { $0.id == id && $0.isField } }
}

extension ScreenElement {
    /// A text with a line break may have done more than being typed.
    fileprivate func holds(_ text: String) -> Bool { !text.contains(where: \.isNewline) && label.contains(text) }
}

extension URL {
    /// Whether the title shows the name of the site, as "GitHub - Where software is built" does for github.com.
    fileprivate func isNamed(in title: String?) -> Bool {
        guard let title, let name = host()?.split(separator: ".").dropLast().last, name.count > 2 else { return false }
        return title.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { $0 == name.lowercased() }
    }
}

extension DecisionGap {
    fileprivate init?(_ error: any Error) {
        switch error as? Problem {
        case .notSignedIn: self = .noKey
        case .invalidKey, .usageLimit: return nil
        default: self = .unreachable
        }
    }
}

extension StepTiming.Outcome {
    init(_ failure: JevClient.Failure) {
        self =
            switch failure {
            case .tooSlow: .tooSlow
            case .offline: .offline
            case .failed: .failed
            case .malformed: .malformed
            case .rejectedKey: .rejectedKey
            case .usedUp: .usedUp
            }
    }
}

extension [Message] {
    /// What Gallium said last.
    fileprivate var lastAnswer: String? {
        guard let message = last(where: { $0.role == .assistant }) else { return nil }
        let texts = message.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }
        return texts.isEmpty ? nil : texts.joined(separator: " ")
    }
}
