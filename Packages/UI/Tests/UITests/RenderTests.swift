import AppKit
import Core
import Foundation
import Hearing
import Models
import Session
import Store
import SwiftUI
import Testing
import Voice

@testable import UI

/// Draws every view in both languages and appearances, for review by eye. Never puts anything on the screen: the
/// window stays far outside of it. Run with `GALLIUM_RENDER=<folder> swift test --filter RenderTests`.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GALLIUM_RENDER"] != nil))
struct RenderTests {
    private struct Look {
        let language: String
        let isDark: Bool
        var name: String { "\(language)-\(isDark ? "dark" : "light")" }
    }

    private static let looks = [
        Look(language: "en", isDark: false), Look(language: "en", isDark: true), Look(language: "de", isDark: false),
        Look(language: "de", isDark: true),
    ]
    private final class Waiting { var windows: [(NSWindow, URL)] = [] }

    private let waiting = Waiting()
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["GALLIUM_RENDER"] ?? "/tmp")

    @Test func pictures() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for look in Self.looks {
            InterfaceLanguage.override.withLock { $0 = Locale(identifier: look.language) }
            try save(pills, as: "pill", look, width: 940)
            try save(
                pills.environment(\._accessibilityReduceTransparency, true), as: "pill-solid", look, width: 940)
            if ProcessInfo.processInfo.environment["GALLIUM_RENDER_ONLY"] != "windows" {
                try save(cards, as: "cards", look, width: 1240)
            }
            try await windows(look)
            try flush()
        }
        InterfaceLanguage.override.withLock { $0 = nil }
    }

    /// Every card about speech that was not taken, one picture each.
    @Test func speechCards() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kinds: [(String, SpeechNotice.Kind)] = [
            ("meant", .wasGalliumMeant), ("no-key", .noKey), ("unreachable", .unreachable),
            ("teach-voice", .teachVoice),
        ]
        for look in Self.looks {
            InterfaceLanguage.override.withLock { $0 = Locale(identifier: look.language) }
            let isGerman = look.language == "de"
            var cards = kinds.map { name, kind in
                (name, SessionSnapshot(hearing: .ready, isMicrophoneOpen: true, speechNotice: SpeechNotice(kind)))
            }
            for (name, doubt) in [("short", VoiceDoubt.tooShort), ("voice", .unknown)] {
                let confirmation = Core.Confirmation(
                    kind: .send, target: isGerman ? "Nachricht senden" : "Send message", app: "com.apple.mail")
                cards.append(
                    (
                        "yes-\(name)",
                        SessionSnapshot(
                            state: .working, confirmation: confirmation, answerBy: Date() + 19, wasYesIgnored: true,
                            hearing: .ready, voiceDoubt: doubt)
                    ))
                cards.append(
                    (
                        "answer-\(name)",
                        SessionSnapshot(
                            state: .working, question: isGerman ? "Welche Anna meinst du?" : "Which Anna do you mean?",
                            wasAnswerIgnored: true, hearing: .ready, voiceDoubt: doubt)
                    ))
            }
            for (name, snapshot) in cards {
                try save(
                    stack(SessionModel(picture: snapshot, confirmationShown: Date() - 11)), as: name, look, width: 440)
            }
            try flush()
        }
        InterfaceLanguage.override.withLock { $0 = nil }
    }

    // MARK: Views

    private func stack(_ model: SessionModel) -> some View {
        PillWithCards {
            PillView(model: model)
        } cards: {
            CardStack(
                model: model, permissions: nil, confirmationKeys: HotkeyCenter.agree.displayName,
                talkKeys: AppSettings().talkHotkey.displayName, needsTalkKey: false, actions: InterfaceActions())
        }
        .padding(20)
    }

    private var pills: some View {
        let states = AppState.allCases.map { state in
            SessionSnapshot(
                state: state, problem: state == .error ? .offline : nil, hearing: .ready,
                isMicrophoneOpen: state == .listening, step: state == .working ? .openApp("com.apple.Safari") : nil,
                pauses: state == .paused ? [.takeover] : [])
        }
        let others = [
            SessionSnapshot(state: .listening, hearing: .ready, isMicrophoneOpen: true, heard: Self.heard),
            SessionSnapshot(state: .paused, hearing: .ready, pauses: [.call]),
            SessionSnapshot(state: .paused, hearing: .ready, isMicrophoneOpen: true, pauses: [.dictation]),
            SessionSnapshot(switches: Switches(micOff: true, voiceOff: true)),
            SessionSnapshot(hearing: .preparing(progress: 0.42)),
            SessionSnapshot(hearing: .ready, outcome: .unconfirmed),
            SessionSnapshot(hearing: .ready, outcome: .notDone),
            SessionSnapshot(state: .working, hearing: .ready, step: .press("cmd+shift+n")),
            SessionSnapshot(hearing: .failed(.unavailable(service: "microphone"))),
        ]
        return LazyVGrid(columns: [GridItem(.fixed(450)), GridItem(.fixed(450))], spacing: 16) {
            ForEach(Array((states + others).enumerated()), id: \.offset) { _, snapshot in
                PillView(model: SessionModel(picture: snapshot))
                PillView(model: SessionModel(picture: snapshot), isOpen: true)
            }
            PillView(model: SessionModel(picture: SessionSnapshot(hearing: .ready)), isTyping: true)
            PillView(
                model: SessionModel(picture: SessionSnapshot(state: .working, hearing: .ready)), isOpen: true,
                isTyping: true)
        }
        .padding(20)
    }

    private static var heard: String {
        InterfaceLanguage.locale.identifier == "de"
            ? "Schreib bitte eine Notiz mit der Einkaufsliste für heute Abend"
            : "Please write a note with the shopping list for tonight"
    }

    private static var answer: String {
        InterfaceLanguage.locale.identifier == "de"
            ? """
            Der Mietvertrag endet am **31. März 2027**. Drei Punkte sind wichtig:

            1. Kündigung bis zum 31. Dezember, *schriftlich*
            2. Kaution von 1.450 € binnen sechs Wochen zurück
            3. Übergabe mit Protokoll

            > Schönheitsreparaturen trägt die Mieterin.

            ```
            Kaution - Abzüge = Auszahlung
            ```
            """
            : """
            The lease ends on **31 March 2027**. Three things matter:

            1. Give notice by 31 December, *in writing*
            2. Deposit of €1,450 back within six weeks
            3. Handover with a protocol

            > The tenant pays for cosmetic repairs.

            ```
            deposit - deductions = payout
            ```
            """
    }

    private static let longTarget = String(repeating: "Lorem ipsum dolor sit amet, ", count: 14) + "END"

    private var cards: some View {
        let isGerman = InterfaceLanguage.locale.identifier == "de"
        let now = Date()
        func confirm(_ kind: Core.Confirmation.Kind, _ target: String, _ app: String, _ ignored: Bool)
            -> SessionSnapshot
        {
            SessionSnapshot(
                state: .working, confirmation: Core.Confirmation(kind: kind, target: target, app: app),
                answerBy: now + 19, wasYesIgnored: ignored, hearing: .ready)
        }
        let request =
            isGerman ? "Worauf muss ich beim Mietvertrag achten?" : "What should I watch out for in the lease?"
        let entries = [Entry(role: .user, text: request), Entry(role: .assistant, text: Self.answer)]
        let short = [
            Entry(role: .user, text: isGerman ? "Speichere das Dokument" : "Save the document"),
            Entry(
                role: .assistant,
                text: isGerman ? "Ich habe Sichern gedrückt." : "I pressed Save."),
        ]
        let columns: [[SessionSnapshot]] = [
            [
                confirm(.send, isGerman ? "Nachricht senden" : "Send message", "com.apple.mail", false),
                confirm(
                    .delete,
                    isGerman ? "Ordner Steuer 2025 in den Papierkorb legen" : "Move folder Taxes 2025 to Trash",
                    "com.apple.finder", true),
                confirm(.send, Self.longTarget, "com.apple.mail", false),
            ],
            [
                SessionSnapshot(state: .speaking, entries: entries, hearing: .ready),
                SessionSnapshot(entries: short, hearing: .ready, outcome: .unconfirmed),
                SessionSnapshot(state: .paused, hearing: .ready, pauses: [.takeover]),
                SessionSnapshot(state: .paused, switches: Switches(micOff: true), pauses: [.takeover]),
                SessionSnapshot(
                    state: .working,
                    plan: TaskPlan(
                        steps: (isGerman
                            ? [
                                "Mails von heute lesen", "Zusammenfassung in Notizen schreiben",
                                "Termin mit Anna für Montag um 10 Uhr in den Kalender eintragen und Raum buchen",
                                "Safari beenden",
                            ]
                            : [
                                "Read today's mails", "Write a summary in Notes",
                                "Add the meeting with Anna on Monday at 10 to the calendar and book a room",
                                "Quit Safari",
                            ]).enumerated().map { PlanStep($1, isDone: $0 < 2) }), hearing: .ready,
                    step: .openApp("com.apple.iCal")),
            ],
            [
                SessionSnapshot(state: .error, problem: .usageLimit(service: "Claude Code"), hearing: .ready),
                SessionSnapshot(state: .thinking, hearing: .ready, notice: .invalidKey(service: "ElevenLabs")),
                SessionSnapshot(
                    state: .working,
                    question: isGerman
                        ? "Meinst du die Notiz von gestern oder die von heute?"
                        : "Do you mean yesterday's note or today's?", wasAnswerIgnored: true, hearing: .ready,
                    voiceDoubt: .unknown),
            ],
        ]
        return HStack(alignment: .top, spacing: 16) {
            ForEach(columns.indices, id: \.self) { column in
                VStack(spacing: 28) {
                    ForEach(columns[column].indices, id: \.self) { row in
                        let model = SessionModel(picture: columns[column][row], confirmationShown: now - 11)
                        PillWithCards {
                            PillView(model: model)
                        } cards: {
                            CardStack(
                                model: model, permissions: nil, confirmationKeys: HotkeyCenter.agree.displayName,
                                talkKeys: AppSettings().talkHotkey.displayName,
                                needsTalkKey: model.snapshot.switches.micOff, actions: InterfaceActions())
                        }
                    }
                }
            }
        }
        .padding(20)
    }

    private func windows(_ look: Look) async throws {
        let store = DefaultsSetupStore(inMemory: SetupChoices())
        let voices = [
            SpokenVoice(id: .system(id: "anna"), name: "Anna", languages: [Locale.Language(identifier: "de")]),
            SpokenVoice(id: .system(id: "ava"), name: "Ava", languages: [Locale.Language(identifier: "en")]),
            SpokenVoice(id: .system(id: "daniel"), name: "Daniel", languages: [Locale.Language(identifier: "en")]),
            SpokenVoice(id: .system(id: "markus"), name: "Markus", languages: [Locale.Language(identifier: "de")]),
        ]
        let setup = SetupModel(
            store: store, secrets: FakeSecretStore(),
            services: FakeSetupServices(statuses: ["claude-code": .ready(.plan), "codex": .signedOut]),
            catalog: FakeVoiceCatalog(voices))
        await setup.findAgents()
        await setup.loadVoices(from: .system)
        let source = FakePermissionSource([.accessibility: .granted, .microphone: .granted])
        let permissions = PermissionModel(source: source, store: store)
        let sentence = EnrollmentSentences.all(in: InterfaceLanguage.language)[1]
        let enrollment = EnrollmentModel(
            enrollment: FakeVoiceEnrollment(),
            phase: .reading(sentence: sentence, number: 2, count: 5, hint: nil),
            isSpeaking: true, words: 6)
        let isGerman = look.language == "de"
        let session = SessionModel(
            picture: SessionSnapshot(
                entries: [
                    Entry(role: .user, text: "?"),
                    Entry(
                        role: .assistant,
                        text: isGerman
                            ? "Ich sehe **Safari** mit einem Artikel über Gallium und daneben deine Notizen."
                            : "I can see **Safari** with an article about gallium, and your notes beside it."),
                ], usage: Usage(inputTokens: 11_300, outputTokens: 1_020, costInUSD: Decimal(string: "0.0164")),
                outcome: .answered))
        for step in OnboardingStep.allCases {
            let model = OnboardingModel(
                setup: setup, permissions: permissions, enrollment: enrollment, session: session, step: step)
            try save(
                OnboardingView(model: model, talkKeys: AppSettings().talkHotkey.displayName),
                as: "onboarding-\(model.number)-\(step.rawValue)", look, width: nil)
        }
        let speaking = SessionModel(
            picture: SessionSnapshot(
                state: .listening, hearing: .ready, isMicrophoneOpen: true,
                heard: isGerman ? "Was siehst du auf" : "What can you see on"))
        let waiting = SessionModel(picture: SessionSnapshot(hearing: .ready))
        for (name, session) in [("waiting", waiting), ("speaking", speaking)] {
            let model = OnboardingModel(
                setup: setup, permissions: permissions, enrollment: enrollment, session: session, step: .firstRequest)
            try save(
                OnboardingView(model: model, talkKeys: AppSettings().talkHotkey.displayName),
                as: "first-\(name)", look, width: nil)
        }
        try save(DryRunView(index: 2).frame(width: 488).padding(24), as: "dryrun-said", look, width: nil)
        try save(DryRunView(index: 4).frame(width: 488).padding(24), as: "dryrun-typing", look, width: nil)
    }

    // MARK: Drawing

    private func save(_ view: some View, as name: String, _ look: Look, width: CGFloat?) throws {
        let content = view.frame(width: width)
            .background {
                if width != nil { Desktop(isDark: look.isDark) } else { Color(nsColor: .windowBackgroundColor) }
            }
            .environment(\.drawsStillOrb, true)
            .environment(\.colorScheme, look.isDark ? .dark : .light)
            .environment(\.locale, Locale(identifier: look.language))
        let host = NSHostingView(rootView: content)
        let size = host.fittingSize
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: look.isDark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil)
        #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        waiting.windows.append((window, folder.appending(path: "\(name)-\(look.name).png")))
    }

    /// Lets all views settle at the same time, then takes the pictures.
    private func flush() throws {
        RunLoop.main.run(until: Date() + 1)
        defer { waiting.windows = [] }
        for (window, file) in waiting.windows {
            defer { window.close() }
            try write(try #require(Self.capture(window)), to: file)
        }
    }

    private func write(_ image: CGImage, to file: URL) throws {
        let picture = NSBitmapImageRep(cgImage: image).converting(to: .sRGB, renderingIntent: .default)
        let data = picture?.representation(using: .png, properties: [:])
        try #require(data).write(to: file)
    }

    /// Takes only this window. Without the permission to capture it falls back to a picture without glass.
    private static func capture(_ window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if CGPreflightScreenCaptureAccess(),
            let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        {
            let capture = unsafeBitCast(symbol, to: Capture.self)
            let onlyThisWindow: UInt32 = 8
            // Without the frame, in full resolution.
            let withoutFrame: UInt32 = 1 | 8
            if let image = capture(.null, onlyThisWindow, UInt32(window.windowNumber), withoutFrame) {
                return image.takeRetainedValue()
            }
        }
        guard let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture.cgImage
    }
}

/// Something busy behind the glass.
private struct Desktop: View {
    let isDark: Bool

    var body: some View {
        Canvas { context, size in
            let colors: [Color] =
                isDark
                ? [Color(red: 0.09, green: 0.11, blue: 0.17), Color(red: 0.24, green: 0.16, blue: 0.22)]
                : [Color(red: 0.90, green: 0.93, blue: 0.97), Color(red: 0.97, green: 0.90, blue: 0.84)]
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            for line in 0..<Int(size.height / 22) {
                let width = size.width * (0.35 + 0.6 * abs(sin(Double(line) * 1.7)))
                let bar = CGRect(x: 24, y: Double(line) * 22 + 9, width: width - 48, height: 5)
                context.fill(
                    Path(roundedRect: bar, cornerRadius: 2.5),
                    with: .color((isDark ? Color.white : .black).opacity(0.10)))
            }
        }
    }
}
