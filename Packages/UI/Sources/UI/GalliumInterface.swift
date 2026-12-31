import AppKit
import Core
import Hearing
import LocalModel
import Session
import Store
import SwiftUI
import Voice

/// Everything the interface shows and controls.
@MainActor
public struct InterfaceParts {
    let session: any SessionController
    let settings: any SettingsStore
    let secrets: any SecretStore
    let setup: any SetupStore
    let services: any SetupServices
    let voices: any VoiceCatalog
    let localModel: any LocalModelControl
    let speechModels: any SpeechModelControl
    let enrollment: any VoiceEnrollment
    let permissions: any PermissionSource
    let microphoneLevels: AsyncStream<Float>?
    let voiceLevels: AsyncStream<Float>?
    let app: AppDetails

    public init(
        session: any SessionController, settings: any SettingsStore, secrets: any SecretStore,
        setup: any SetupStore, services: any SetupServices, voices: any VoiceCatalog,
        localModel: any LocalModelControl, speechModels: any SpeechModelControl, enrollment: any VoiceEnrollment,
        permissions: any PermissionSource,
        microphoneLevels: AsyncStream<Float>? = nil, voiceLevels: AsyncStream<Float>? = nil,
        app: AppDetails = AppDetails()
    ) {
        self.session = session
        self.settings = settings
        self.secrets = secrets
        self.setup = setup
        self.services = services
        self.voices = voices
        self.localModel = localModel
        self.speechModels = speechModels
        self.enrollment = enrollment
        self.permissions = permissions
        self.microphoneLevels = microphoneLevels
        self.voiceLevels = voiceLevels
        self.app = app
    }
}

/// The whole interface: pill, cards, shortcuts, onboarding and settings. The app keeps one and calls `start` once.
@MainActor
public final class GalliumInterface {
    public let session: SessionModel
    let setup: SetupModel
    let localModel: LocalModelSetup
    let speechModels: SpeechModelSetup
    let permissions: PermissionModel
    let enrollment: EnrollmentModel
    let hotkeys: HotkeyCenter

    private let escape: EscapeWatcher
    let place = SettingsPlace()
    /// Tests replace it, so that they put nothing on the screen.
    var present: (NSWindow) -> Void = {
        $0.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    private let app: AppDetails
    private var pill: PillPanelController?
    private var onboarding: NSWindow?
    private var settings: NSWindow?

    public init(_ parts: InterfaceParts) {
        let session = SessionModel(
            session: parts.session, microphoneLevels: parts.microphoneLevels, voiceLevels: parts.voiceLevels)
        self.session = session
        setup = SetupModel(
            store: parts.setup, secrets: parts.secrets, services: parts.services, catalog: parts.voices)
        localModel = LocalModelSetup(parts.localModel, setup: setup)
        speechModels = SpeechModelSetup(parts.speechModels, setup: setup)
        permissions = PermissionModel(source: parts.permissions, store: parts.setup)
        enrollment = EnrollmentModel(enrollment: parts.enrollment)
        hotkeys = HotkeyCenter(
            settings: parts.settings, registrar: SystemHotkeyRegistrar(), model: session,
            confirmationKeys: SystemConfirmationKeys())
        escape = EscapeWatcher(model: session)
        app = parts.app
    }

    /// Shows the pill, and onboarding until it was finished once. `-skipOnboarding YES` leaves it out in tests.
    public func start(skipsOnboarding: Bool = UserDefaults.standard.bool(forKey: "skipOnboarding")) {
        hotkeys.start()
        escape.start()
        permissions.watch()
        Task { await setup.findAgents() }
        let pill = PillPanelController { Overlay(interface: self, keyboard: $0) }
        pill.show()
        self.pill = pill
        if !skipsOnboarding, !setup.choices.isOnboardingFinished { openOnboarding() }
    }

    public func openOnboarding() {
        if onboarding == nil {
            let model = OnboardingModel(
                setup: setup, permissions: permissions, enrollment: enrollment, session: session
            ) { [weak self] in self?.onboarding?.close() }
            onboarding = Self.window(
                OnboardingView(model: model, talkKeys: hotkeys.name(of: .talk)), title: .ui("onboarding.window"),
                size: OnboardingView.size
            ) { [weak self] in self?.onboarding = nil }
        }
        show(onboarding)
    }

    public func openSettings(_ section: SettingsSection) {
        place.section = section
        if settings == nil {
            settings = Self.settingsWindow(
                SettingsView(
                    place: place, session: session, setup: setup, localModel: localModel,
                    speechModels: speechModels, permissions: permissions, enrollment: enrollment, hotkeys: hotkeys,
                    app: app, startOnboarding: { [weak self] in self?.openOnboarding() })
            ) { [weak self] in self?.settings = nil }
        }
        show(settings)
    }

    var actions: InterfaceActions {
        InterfaceActions(
            openSettings: { [weak self] in self?.openSettings($0) },
            grant: { [weak self] permission in
                self?.openSettings(.privacy)
                self?.permissions.request(permission)
            })
    }

    private func show(_ window: NSWindow?) {
        if let window { present(window) }
    }

    static let settingsStyle: NSWindow.StyleMask = [
        .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
    ]

    /// A window with the system's glass sidebar. Its title and toolbar come from the view.
    static func settingsWindow(
        _ content: some View,
        in window: InterfaceWindow = InterfaceWindow(
            contentRect: CGRect(origin: .zero, size: SettingsView.size), styleMask: settingsStyle, backing: .buffered,
            defer: true),
        closed: @escaping () -> Void
    ) -> NSWindow {
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.closed = closed
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        // Without a toolbar from the start, the sidebar would begin below the title bar.
        let toolbar = NSToolbar()
        // Otherwise the bar keeps room for labels below its icons.
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        let host = NSHostingController(rootView: content)
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = host
        window.setContentSize(SettingsView.size)
        window.center()
        return window
    }

    static func window(
        _ content: some View, title: LocalizedStringResource, size: CGSize, closed: @escaping () -> Void
    ) -> NSWindow {
        let window = InterfaceWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = title.string
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovableByWindowBackground = true
        window.closed = closed
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        // As the content view itself, the host would make the open window taller by the title bar.
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        // Not the content size: that would add the height of the title bar, which lies over the content here.
        window.setFrame(CGRect(origin: .zero, size: size), display: false)
        window.center()
        return window
    }
}

/// Tells when it was closed.
class InterfaceWindow: NSWindow {
    var closed: () -> Void = {}

    override func close() {
        super.close()
        closed()
    }

    override func sendEvent(_ event: NSEvent) {
        if !InputOrigin.isOwnKey(event) { super.sendEvent(event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        InputOrigin.isOwnKey(event) || super.performKeyEquivalent(with: event)
    }
}

/// Pill and cards.
private struct Overlay: View {
    let interface: GalliumInterface
    let keyboard: PillKeyboard
    /// Light or dark like what lies behind the orb, whatever the user chose for the Mac.
    @State private var backdrop: ColorScheme?
    @Environment(\.colorScheme) private var system

    var body: some View {
        PillWithCards {
            PillView(
                model: interface.session, keyboard: keyboard, talkKeys: interface.hotkeys.name(of: .talk),
                needsTalkKey: interface.hotkeys.needsTalkKey)
        } cards: {
            CardStack(
                model: interface.session, permissions: interface.permissions,
                confirmationKeys: interface.hotkeys.canAgree ? HotkeyCenter.agree.displayName : nil,
                talkKeys: interface.hotkeys.name(of: .talk), needsTalkKey: interface.hotkeys.needsTalkKey,
                actions: interface.actions)
        }
        .environment(\.colorScheme, backdrop ?? system)
        .background(alignment: .top) { BackdropProbe { backdrop = $0 } }
    }
}
