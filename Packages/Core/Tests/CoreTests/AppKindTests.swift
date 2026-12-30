import Testing

@testable import Core

@Suite struct AppKindTests {
    @Test(arguments: [
        ("Browser", AppKind.browser), ("den Browser", .browser), ("meinen Browser", .browser),
        ("Standardbrowser", .browser), ("den Standard-Browser", .browser), ("my default browser", .browser),
        ("the web browser", .browser), ("meine E-Mails", .mail), ("mail app", .mail), ("Kalender", .calendar),
        ("texteditor", .textEditor),
    ]) func peopleNameTheKind(text: String, kind: AppKind) {
        #expect(AppKind(named: text) == kind)
    }

    @Test(arguments: ["", "Browser schließen", "BrowserStack", "Safari", "Terminal", "Standard", "the"])
    func everythingElseIsNoKind(text: String) {
        #expect(AppKind(named: text) == nil)
    }

    @Test func aSentenceSpeaksOfAKind() {
        #expect(AppKind.mentioned(in: "Ich brauche mal den Browser.") == .browser)
        #expect(AppKind.mentioned(in: "Could you open my text editor?") == .textEditor)
        #expect(AppKind.mentioned(in: "Open Safari") == nil)
        #expect(AppKind.mentioned(in: "Den Browser und den Kalender") == nil)
    }

    @Test func everyMacHasABrowser() {
        #expect(AppKind.browser.defaultApp != nil)
        #expect(AppKind.defaults()[.browser] == AppKind.browser.defaultApp)
    }
}
