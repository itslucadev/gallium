import AppKit
import Core
import Foundation
import Hearing
import LocalModel
import Models
import Session
import Store
import SwiftUI
import Testing
import Voice

@testable import UI

/// Draws the settings window with its glass, far outside of the screen, for review by eye.
///
///     GALLIUM_SETTINGS=<folder> swift test --filter SettingsPictures
///
/// - `GALLIUM_ONLY=<text>`: only pictures whose name contains it.
/// - `GALLIUM_ACCENT=<number>`: as if this was the accent of the Mac, for example 4 for blue.
/// - `GALLIUM_APP=<path of Gallium.app>`: takes the icon for the about page from there.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GALLIUM_SETTINGS"] != nil))
struct SettingsPictures {
    /// Everything a page can show.
    @MainActor
    private struct Scene {
        var section = SettingsSection.general
        var choices = SetupChoices()
        var keys: Set<SecretName> = [.elevenLabs]
        var services = FakeSetupServices(
            statuses: ["claude-code": .ready(.plan), "codex": .signedOut, "antigravity": .notInstalled])
        /// Every check goes on and on.
        var isChecking = false
        var catalog: any VoiceCatalog = FakeVoiceCatalog(SettingsPictures.voices)
        var switches = Switches()
        var permissions = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, PermissionStatus.granted) })
        var requested: Permission?
        var microphones = [Microphone(id: "1", name: "MacBook Pro")]
        var enrollment: EnrollmentModel.Phase?
        var hasConflict = false
        var localModel = LocalModelState.absent
        var speechModels = FakeSpeechModels.example
        /// What was typed as the address of a model, and what came of it.
        var search = (address: "", phase: SpeechModelSearch.Phase.idle)
        var isDataOpen = false
        /// Shows the end of a long page.
        var isAtEnd = false
        /// Leads into the licenses.
        var path: ([LicenseNotice]) -> [LicensePage] = { _ in [] }
        /// What the user did on the page.
        var act: @MainActor (SetupModel) async -> Void = { _ in }

        init(_ section: SettingsSection, _ change: (inout Scene) -> Void = { _ in }) {
            self.section = section
            choices.model = ModelChoice()
            choices.voice = .elevenLabs(id: "sarah")
            change(&self)
        }
    }

    private static let voices = [
        SpokenVoice(id: .elevenLabs(id: "sarah"), name: "Sarah"),
        SpokenVoice(id: .elevenLabs(id: "george"), name: "George"),
        SpokenVoice(id: .system(id: "anna"), name: "Anna", languages: [Locale.Language(identifier: "de")]),
        SpokenVoice(id: .system(id: "ava"), name: "Ava", languages: [Locale.Language(identifier: "en")]),
    ]

    private final class Waiting {
        var pictures: [(window: NSWindow, backdrop: NSWindow, file: URL, isAtEnd: Bool)] = []
    }

    private let waiting = Waiting()
    private static let environment = ProcessInfo.processInfo.environment
    private let folder = URL(filePath: environment["GALLIUM_SETTINGS"] ?? "/tmp")

    @Test func pictures() async throws {
        if let accent = Self.environment["GALLIUM_ACCENT"].flatMap(Int.init) {
            UserDefaults.standard.setVolatileDomain(
                ["AppleAccentColor": accent], forName: UserDefaults.argumentDomain)
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        try #require(CGPreflightScreenCaptureAccess(), "Screen Recording is needed; this never asks for it")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { InterfaceLanguage.override.withLock { $0 = nil } }
        for section in SettingsSection.allCases {
            for isDark in [false, true] { try await draw(section.rawValue, "de", isDark: isDark, Scene(section)) }
        }
        try await flush()
        for section in [SettingsSection.general, .about, .listening, .privacy] {
            for isDark in [false, true] { try await draw(section.rawValue, "en", isDark: isDark, Scene(section)) }
        }
        try await flush()
        for (name, scene) in Self.states { try await draw(name, "de", isDark: false, scene) }
        for (name, phase) in Self.phases { try drawSheet(name, phase) }
        try await flush()
    }

    private static var states: [(String, Scene)] {
        func model(_ provider: ModelProvider, _ change: (inout Scene) -> Void = { _ in }) -> Scene {
            Scene(.model) {
                $0.choices.model = ModelChoice(provider: provider.id)
                change(&$0)
            }
        }
        return [
            (
                "model-local",
                model(.claudeCode) {
                    $0.keys = [.openRouter]
                    $0.choices.usesLocalModel = true
                    $0.localModel = .ready
                }
            ),
            (
                "model-local-loading",
                model(.claudeCode) {
                    $0.keys = [.openRouter]
                    $0.choices.usesLocalModel = true
                    $0.localModel = .downloading(0.42)
                }
            ),
            (
                "model-local-failed",
                model(.claudeCode) {
                    $0.keys = [.openRouter]
                    $0.choices.usesLocalModel = true
                    $0.localModel = .failed(LocalModelState.diskFull)
                }
            ),
            ("general-auto", Scene(.general) { $0.choices.confirmation = .auto }),
            ("general-full", Scene(.general) { $0.choices.confirmation = .full }),
            (
                "listening-models",
                Scene(.listening) {
                    $0.microphones = []
                    $0.isAtEnd = true
                    $0.speechModels.chosen = "parakeet-ultra"
                    $0.speechModels.entries[1].state = .downloading(0.42)
                    $0.speechModels.entries.append(FakeSpeechModels.added)
                }
            ),
            (
                "listening-models-broken",
                Scene(.listening) {
                    $0.microphones = []
                    $0.isAtEnd = true
                    $0.speechModels.chosen = "parakeet-ultra"
                    $0.speechModels.entries[1].state = .failed(.offline)
                    $0.speechModels.entries.append(.init(FakeSpeechModels.added.model, .broken))
                }
            ),
            (
                "listening-models-found",
                Scene(.listening) {
                    $0.isAtEnd = true
                    $0.search = ("https://huggingface.co/somebody/some-speech-model", .found(FakeSpeechModels.offer))
                    $0.speechModels.entries.append(FakeSpeechModels.added)
                }
            ),
            (
                "listening-models-refused",
                Scene(.listening) {
                    $0.isAtEnd = true
                    $0.search = (
                        "TelegramMessenger/TinyASR",
                        .refused(
                            .unsupported(
                                found: "TinyASR (tzf)",
                                supported: ["Parakeet TDT (Core ML)", "GGUF + audio mmproj"]))
                    )
                }
            ),
            ("listening-key", Scene(.listening) { $0.choices.listening = .whileKeyHeld }),
            (
                "listening-micoff",
                Scene(.listening) {
                    $0.switches.micOff = true
                    $0.microphones = []
                }
            ),
            (
                "listening-conflict",
                Scene(.listening) {
                    $0.choices.listening = .whileKeyHeld
                    $0.hasConflict = true
                    $0.enrollment = .failed(.unexpected(detail: ""))
                }
            ),
            ("voice-key", Scene(.voice) { $0.keys = [] }),
            (
                "voice-checking",
                Scene(.voice) {
                    $0.keys = []
                    $0.isChecking = true
                    $0.act = { setup in
                        Task { await setup.save("sk-test", as: .elevenLabs) }
                        await Task.yield()
                    }
                }
            ),
            (
                "voice-rejected",
                Scene(.voice) {
                    $0.keys = []
                    $0.services.problem = .invalidKey(service: "ElevenLabs")
                    $0.act = { _ = await $0.save("sk-test", as: .elevenLabs) }
                }
            ),
            ("voice-loading", Scene(.voice) { $0.catalog = StubbornCatalog(problem: nil) }),
            (
                "voice-failed",
                Scene(.voice) { $0.catalog = StubbornCatalog(problem: .unavailable(service: "ElevenLabs")) }
            ),
            ("voice-macos", Scene(.voice) { $0.choices.voice = .system(id: nil) }),
            ("voice-missing", Scene(.voice) { $0.choices.voice = .elevenLabs(id: "gone") }),
            ("model-signedout", model(.codex)),
            ("model-absent", model(.antigravity)),
            ("model-own", model(.custom)),
            (
                "model-own-failed",
                model(.custom) {
                    $0.choices.model?.address = URL(string: "http://example.com")
                    $0.choices.customAddress = URL(string: "http://example.com")
                    $0.services.addressProblem = .insecure
                }
            ),
            (
                "model-openrouter",
                model(.openRouter) {
                    $0.keys = [.openRouter]
                    $0.services.names = ["anthropic/claude-haiku-5.5"]
                }
            ),
            ("model-openrouter-key", model(.openRouter)),
            (
                "model-openrouter-checking",
                model(.openRouter) {
                    $0.keys = [.openRouter]
                    $0.isChecking = true
                }
            ),
            (
                "model-openrouter-failed",
                model(.openRouter) {
                    $0.keys = [.openRouter]
                    $0.services.problem = .offline
                }
            ),
            (
                "model-none",
                Scene(.model) {
                    $0.choices.model = nil
                    $0.services.statuses = [:]
                }
            ),
            (
                "privacy-missing",
                Scene(.privacy) {
                    $0.permissions = [.microphone: .granted, .systemAudio: .unknown]
                    $0.requested = .screenRecording
                }
            ),
            ("privacy-open", Scene(.privacy) { $0.isDataOpen = true }),
            ("licenses", Scene(.about) { $0.path = { _ in [.list] } }),
            (
                "license-text",
                Scene(.about) { $0.path = { [.list, .notice($0.first { $0.name == "FluidAudio" }!)] } }
            ),
        ]
    }

    private static var phases: [(String, EnrollmentModel.Phase)] {
        [
            ("preparing", .preparing(0.4)),
            (
                "reading",
                .reading(sentence: "Schreib bitte eine kurze Notiz für den Einkauf.", number: 2, count: 5, hint: nil)
            ),
            ("finished", .finished(Microphone(id: "1", name: "MacBook Pro"))),
            ("failed", .failed(.unavailable(service: "microphone"))),
        ]
    }

    // MARK: Drawing

    private func isWanted(_ file: String) -> Bool { Self.environment["GALLIUM_ONLY"].map(file.contains) ?? true }

    private func draw(_ name: String, _ language: String, isDark: Bool, _ scene: Scene) async throws {
        let file = "\(name)-\(language)-\(isDark ? "dark" : "light").png"
        guard isWanted(file) else { return }
        InterfaceLanguage.override.withLock { $0 = Locale(identifier: language) }
        let store = DefaultsSetupStore(inMemory: scene.choices)
        let secrets = FakeSecretStore()
        for key in scene.keys { try secrets.save(Secret("sk-test"), as: key) }
        let setup = SetupModel(
            store: store, secrets: secrets,
            services: scene.isChecking ? EndlessChecks(services: scene.services) : scene.services,
            catalog: scene.catalog)
        await scene.act(setup)
        let session = SessionModel(picture: SessionSnapshot(switches: scene.switches, hearing: .ready))
        let source = FakePermissionSource(scene.permissions)
        let permissions = PermissionModel(source: source, store: store)
        if let requested = scene.requested { permissions.request(requested) }
        var settings = AppSettings()
        settings.listening = scene.choices.listening.rawValue
        if scene.hasConflict { settings.micOffHotkey = settings.talkHotkey }
        let hotkeys = HotkeyCenter(
            settings: FakeSettingsStore(settings), registrar: FakeRegistrar(), model: session,
            confirmationKeys: FakeConfirmationKeys())
        hotkeys.start()
        var app = AppDetails(
            version: "0.1.0", notices: try Self.notices(),
            login: AppDetails.Login(isOn: .constant(true), refresh: {}),
            updates: AppDetails.Updates(checksAutomatically: .constant(true), canCheck: { true }, check: {}))
        app.icon = Self.environment["GALLIUM_APP"].map { NSWorkspace.shared.icon(forFile: $0) }
        let place = SettingsPlace()
        place.section = scene.section
        place.path = scene.path(app.notices)
        let view = SettingsView(
            place: place, session: session, setup: setup,
            localModel: LocalModelSetup(FakeLocalModel(state: scene.localModel), setup: setup, state: scene.localModel),
            speechModels: SpeechModelSetup(
                FakeSpeechModels(scene.speechModels), setup: setup, snapshot: scene.speechModels,
                search: SpeechModelSearch(
                    FakeSpeechModels(), address: scene.search.address, phase: scene.search.phase)),
            permissions: permissions,
            enrollment: EnrollmentModel(
                enrollment: FakeVoiceEnrollment(events: scene.microphones.map { .finished($0) }),
                phase: scene.enrollment ?? .idle,
                microphones: scene.microphones), hotkeys: hotkeys, app: app, isDataOpen: scene.isDataOpen)
        let window = PictureWindow.make(CGRect(origin: .zero, size: SettingsView.size), GalliumInterface.settingsStyle)
        _ = GalliumInterface.settingsWindow(
            view.environment(\.controlActiveState, .key).environment(\.locale, InterfaceLanguage.locale), in: window
        ) {}
        #expect(window.frame.size == SettingsView.size)
        save(window, as: file, isDark: isDark, isAtEnd: scene.isAtEnd)
    }

    /// A sheet is a window of its own, so it gets its own picture.
    private func drawSheet(_ name: String, _ phase: EnrollmentModel.Phase) throws {
        let file = "enrollment-\(name)-de-light.png"
        guard isWanted(file) else { return }
        InterfaceLanguage.override.withLock { $0 = Locale(identifier: "de") }
        let enrollment = EnrollmentModel(
            enrollment: FakeVoiceEnrollment(), phase: phase, isSpeaking: true, words: 3,
            skippable: Locale.Language(identifier: "de"))
        let sheet = EnrollmentSheet(
            enrollment: enrollment, session: SessionModel(picture: SessionSnapshot()), startsAtOnce: false)
        let host = NSHostingView(rootView: sheet.environment(\.locale, InterfaceLanguage.locale).ignoresSafeArea())
        let window = PictureWindow.make(
            CGRect(origin: .zero, size: host.fittingSize), [.titled, .fullSizeContentView])
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.setFrame(CGRect(origin: .zero, size: host.fittingSize), display: false)
        save(window, as: file, isDark: false)
    }

    private static func notices() throws -> [LicenseNotice] {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../docs/licenses")
        let models = [("LocalVQE 1.3", "Apache-2.0"), ("Parakeet TDT 0.6B v3", "CC-BY-4.0"), ("Silero VAD", "MIT")]
        return try LicenseNotice.load(from: folder.standardized)
            + models.map { LicenseNotice(name: $0.0, license: $0.1, kind: .model, text: "") }
    }

    private func save(_ window: PictureWindow, as file: String, isDark: Bool, isAtEnd: Bool = false) {
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        let backdrop = PictureWindow.make(window.frame.insetBy(dx: -24, dy: -24), .borderless)
        backdrop.contentView = NSHostingView(
            rootView: LinearGradient(
                colors: [Color(hex: 0x2F8FD0), Color(hex: 0x8FC6E8), Color(hex: 0xF3C9A6), Color(hex: 0xE88F5A)],
                startPoint: .top, endPoint: .bottom))
        window.orderBack(nil)
        backdrop.orderBack(nil)
        // Only tells the controls; the window server knows nothing of it, so no other app loses the focus.
        window.becomeKey()
        window.becomeMain()
        #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(backdrop.frame) })
        waiting.pictures.append((window, backdrop, folder.appending(path: file), isAtEnd))
    }

    /// Lets all views load and settle at the same time, then takes the pictures. Texts are looked up while drawing, so
    /// all of them need the same language.
    private func flush() async throws {
        try await Task.sleep(for: .milliseconds(1500))
        defer { waiting.pictures = [] }
        for picture in waiting.pictures where picture.isAtEnd { Self.scrollToEnd(picture.window.contentView) }
        if waiting.pictures.contains(where: \.isAtEnd) { try await Task.sleep(for: .milliseconds(500)) }
        for (window, backdrop, file, _) in waiting.pictures {
            defer {
                window.close()
                backdrop.close()
            }
            let image = try #require(Self.capture(window, over: backdrop))
            let picture = NSBitmapImageRep(cgImage: image).converting(to: .sRGB, renderingIntent: .default)
            try #require(picture?.representation(using: .png, properties: [:])).write(to: file)
        }
    }

    /// The page is the scroll view with the most to show.
    private static func scrollToEnd(_ view: NSView?) {
        func all(_ view: NSView) -> [NSScrollView] {
            [view as? NSScrollView].compactMap { $0 } + view.subviews.flatMap(all)
        }
        let hidden = { (page: NSScrollView) in (page.documentView?.frame.height ?? 0) - page.contentSize.height }
        guard let page = view.map(all)?.max(by: { hidden($0) < hidden($1) }), let content = page.documentView else {
            return
        }
        content.scroll(CGPoint(x: 0, y: content.isFlipped ? content.frame.height : 0))
        page.reflectScrolledClipView(page.contentView)
    }

    /// Both windows, composed by the window server, so that the glass shows what lies behind it.
    private static func capture(_ window: NSWindow, over backdrop: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else {
            return nil
        }
        var ids = [window, backdrop].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        guard let list = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        let withoutFrameInFullResolution: UInt32 = 1 | 8
        return unsafeBitCast(symbol, to: Capture.self)(.null, list, withoutFrameInFullResolution)?.takeRetainedValue()
    }
}

/// Never in front, but drawn as if it were the active window.
private final class PictureWindow: InterfaceWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    // AppKit asks these when it draws controls and the title bar.
    @objc(_hasActiveAppearance) func hasActiveAppearance() -> Bool { true }
    @objc(_hasKeyAppearance) func hasKeyAppearance() -> Bool { true }
    @objc(_hasMainAppearance) func hasMainAppearance() -> Bool { true }
    @objc(_hasActiveControls) func hasActiveControls() -> Bool { true }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    static func make(_ frame: CGRect, _ style: NSWindow.StyleMask) -> PictureWindow {
        let window = PictureWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        return window
    }
}

private struct EndlessChecks: SetupServices {
    let services: FakeSetupServices

    func status(of provider: ModelProvider) async -> AgentStatus? { await services.status(of: provider) }
    func check(_ choice: ModelChoice, newKey: Secret?) async throws -> Billing {
        try await Task.sleep(for: .seconds(60))
        return .metered
    }
    func storedForm(of key: Secret, for choice: ModelChoice) throws -> Secret { key }
    func models(for choice: ModelChoice) async throws -> [String] { [] }
    func checkVoiceKey(_ key: Secret) async throws { try await Task.sleep(for: .seconds(60)) }
}

/// Never answers, or only with a problem.
private struct StubbornCatalog: VoiceCatalog {
    let problem: Problem?

    func voices(from provider: VoiceProvider) async throws -> [SpokenVoice] {
        if let problem { throw problem }
        try await Task.sleep(for: .seconds(60))
        return []
    }

    func preview(_ voice: SpokenVoice, in language: Locale.Language) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
