import AppKit
import Carbon.HIToolbox
import Hearing
import LocalModel
import Session
import Store
import SwiftUI
import Testing
import Voice

@testable import UI

@MainActor
struct WindowTests {
    /// The title bar lies over the content, so it must not add an empty strip below.
    @Test func aWindowIsExactlyAsLargeAsItsContent() {
        let window = GalliumInterface.window(Color.clear, title: .ui("onboarding.window"), size: OnboardingView.size) {}
        #expect(window.frame.size == OnboardingView.size)
        #expect(window.contentView?.frame.size == OnboardingView.size)
        #expect(!window.isVisible)
    }

    /// In the running app SwiftUI makes a window taller by the title bar when its host is the content view itself.
    /// That does not happen in a package test, so this checks the structure that prevents it.
    @Test func theHostIsNotTheContentViewItself() throws {
        let window = GalliumInterface.window(Color.clear, title: .ui("onboarding.window"), size: OnboardingView.size) {}
        let content = try #require(window.contentView)
        #expect(!(content is NSHostingView<Color>))
        let host = try #require(content.subviews.first as? NSHostingView<Color>)
        #expect(host.frame == content.bounds)
    }

    /// Here the host is the content view itself, for the glass sidebar.
    @Test func theSettingsWindowIsExactlyAsLargeAsItsContent() {
        let window = GalliumInterface.settingsWindow(settings(SettingsPlace())) {}
        window.layoutIfNeeded()
        #expect(window.frame.size == SettingsView.size)
        #expect(window.contentMinSize.width == SettingsView.size.width)
        #expect(window.contentMaxSize.width == SettingsView.size.width)
        #expect(!window.isVisible)
    }

    /// The rows of the sidebar are buttons of our own, so what a system list does by itself is checked here.
    @Test func theSidebarWorksWithTheKeyboardAndVoiceOver() async throws {
        let place = SettingsPlace()
        let window = GalliumInterface.settingsWindow(settings(place), in: KeyWindow.make()) {}
        // Far outside of every screen. Without being ordered in, the views get neither focus nor accessibility.
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        defer { window.close() }
        #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        window.becomeKey()
        // To the view with the focus: the window drops keys that come from Gallium itself.
        func press(_ key: Int, _ character: Int) throws {
            let text = String(try #require(UnicodeScalar(character)))
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(key)))
            window.firstResponder?.keyDown(with: event)
        }
        // The sidebar has the focus from the start.
        #expect(
            await eventually { window.firstResponder.map { "\(type(of: $0))" == "KeyViewProxy" } ?? false },
            "\(window.firstResponder as Any)")
        // SwiftUI takes keys only a moment after the view has the focus, and says nowhere when.
        for _ in 0..<5 where place.section == .general {
            try press(kVK_DownArrow, NSDownArrowFunctionKey)
            _ = await eventually { place.section != .general }
        }
        #expect(place.section == .listening)
        for section in [SettingsSection.voice, .model, .privacy, .about, .about] {
            try press(kVK_DownArrow, NSDownArrowFunctionKey)
            #expect(await eventually { place.section == section })
        }
        try press(kVK_UpArrow, NSUpArrowFunctionKey)
        #expect(await eventually { place.section == .privacy })

        // As VoiceOver sees it.
        Self.tellAccessibility(isOn: true)
        defer { Self.tellAccessibility(isOn: false) }
        func rows() -> [String: AccessibleElement] {
            Dictionary(AccessibleElement(window).all.map { ($0.identifier, $0) }) { first, _ in first }
        }
        // On a busy Mac the rows are there before their labels.
        #expect(
            await eventually {
                let rows = rows()
                return rows["settings.privacy"]?.isSelected == true
                    && SettingsSection.allCases.allSatisfy { rows["settings.\($0.rawValue)"]?.label == $0.title.string }
            })
        let found = rows()
        for section in SettingsSection.allCases {
            let row = try #require(found["settings.\(section.rawValue)"], "\(section)")
            #expect(row.role == "AXButton")
            #expect(row.label == section.title.string)
            #expect(row.isSelected == (section == .privacy), "\(section)")
        }
        found["settings.voice"]?.press()
        #expect(await eventually { place.section == .voice })
    }

    /// SwiftUI describes its views only while an assistive app is there.
    private static func tellAccessibility(isOn: Bool) {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        (NSApplication.shared as NSObject).perform(set, with: NSNumber(value: isOn), with: "AXEnhancedUserInterface")
    }

    private func settings(_ place: SettingsPlace) -> SettingsView {
        let store = DefaultsSetupStore(inMemory: SetupChoices())
        let session = SessionModel(picture: SessionSnapshot())
        let setup = SetupModel(
            store: store, secrets: FakeSecretStore(), services: FakeSetupServices(), catalog: FakeVoiceCatalog())
        return SettingsView(
            place: place, session: session, setup: setup,
            localModel: LocalModelSetup(FakeLocalModel(), setup: setup),
            speechModels: SpeechModelSetup(FakeSpeechModels(), setup: setup),
            permissions: PermissionModel(source: FakePermissionSource(), store: store),
            enrollment: EnrollmentModel(enrollment: FakeVoiceEnrollment()),
            hotkeys: HotkeyCenter(
                settings: FakeSettingsStore(), registrar: FakeRegistrar(), model: session,
                confirmationKeys: FakeConfirmationKeys()))
    }
}

/// Behaves like the active window without being on the screen.
private final class KeyWindow: InterfaceWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }

    static func make() -> KeyWindow {
        KeyWindow(
            contentRect: CGRect(origin: .zero, size: SettingsView.size), styleMask: GalliumInterface.settingsStyle,
            backing: .buffered, defer: true)
    }

    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// The nodes of SwiftUI answer the questions of accessibility without conforming to its protocol.
@MainActor
private struct AccessibleElement {
    private let object: NSObject

    init(_ object: NSObject) { self.object = object }

    var identifier: String { read("accessibilityIdentifier") as? String ?? "" }
    var label: String? { read("accessibilityLabel") as? String }
    var role: String? { read("accessibilityRole") as? String }
    var isSelected: Bool {
        object.responds(to: NSSelectorFromString("isAccessibilitySelected"))
            && object.value(forKey: "accessibilitySelected") as? Bool == true
    }
    var all: [AccessibleElement] {
        let children = read("accessibilityChildren") as? [Any] ?? []
        return [self] + children.compactMap { $0 as? NSObject }.flatMap { AccessibleElement($0).all }
    }

    func press() { _ = object.perform(NSSelectorFromString("accessibilityPerformPress")) }

    private func read(_ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
}
