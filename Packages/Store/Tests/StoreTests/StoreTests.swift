import Core
import Foundation
import Store
import Testing

/// A path as suite name keeps the file out of the user's preferences.
private func temporarySuite() -> String {
    FileManager.default.temporaryDirectory.appending(path: "gallium-tests-\(UUID().uuidString)").path
}

@Test func settingsSurviveARestart() {
    let suite = temporarySuite()
    defer { try? FileManager.default.removeItem(atPath: suite + ".plist") }

    UserDefaultsSettingsStore(suite: suite).update { $0.switches.micOff = true }
    let restarted = UserDefaultsSettingsStore(suite: suite)
    #expect(restarted.current.switches == Switches(micOff: true, voiceOff: false))
}

@Test func settingsFromAnOlderVersionKeepDefaultsForNewFields() throws {
    let old = Data(#"{"switches":{"micOff":false,"voiceOff":true}}"#.utf8)
    var expected = AppSettings()
    expected.switches.voiceOff = true
    #expect(try JSONDecoder().decode(AppSettings.self, from: old) == expected)
}

@Test func observersGetTheCurrentSettingsAndEveryChange() async {
    let suite = temporarySuite()
    defer { try? FileManager.default.removeItem(atPath: suite + ".plist") }
    let store = UserDefaultsSettingsStore(suite: suite)
    var changes = store.changes().makeAsyncIterator()
    #expect(await changes.next() == AppSettings())
    store.update { $0.switches.voiceOff = true }
    #expect(await changes.next()?.switches.voiceOff == true)
}

@Test func secretsAreSavedReplacedAndRemoved() throws {
    let service = "gallium-tests-\(UUID().uuidString)"
    let store = KeychainSecretStore(service: service)
    defer { try? store.remove(.openRouter) }

    #expect(try store.secret(.openRouter) == nil)
    try store.save(Secret("first"), as: .openRouter)
    try store.save(Secret("second"), as: .openRouter)
    #expect(try store.secret(.openRouter) == Secret("second"))
    #expect(try store.secret(.elevenLabs) == nil)
    try store.remove(.openRouter)
    try store.remove(.openRouter)
    #expect(try store.secret(.openRouter) == nil)
}

@Test func secretsNeverPrintTheirValue() {
    let secret = Secret("hunter2")
    var dumped = ""
    dump([secret], to: &dumped)
    for text in ["\(secret)", String(reflecting: secret), String(describing: Optional(secret)), dumped] {
        #expect(!text.contains("hunter2"))
    }
    #expect(secret.reveal() == "hunter2")
}

@Test(.timeLimit(.minutes(1))) func updatingWhileObserversComeAndGoDoesNotFreeze() async {
    let suite = "test.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let store = UserDefaultsSettingsStore(suite: suite)
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<200 {
            group.addTask {
                let observer = Task { for await _ in store.changes() {} }
                store.update { $0.switches.micOff.toggle() }
                observer.cancel()
                await observer.value
            }
        }
    }
    #expect(!store.current.switches.micOff)
}
