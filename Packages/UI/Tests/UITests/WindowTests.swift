import AppKit
import SwiftUI
import Testing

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
        let window = GalliumInterface.window(Color.clear, title: .ui("settings.window"), size: SettingsView.size) {}
        let content = try #require(window.contentView)
        #expect(!(content is NSHostingView<Color>))
        let host = try #require(content.subviews.first as? NSHostingView<Color>)
        #expect(host.frame == content.bounds)
    }
}
