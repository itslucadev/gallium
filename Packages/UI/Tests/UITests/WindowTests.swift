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
}
