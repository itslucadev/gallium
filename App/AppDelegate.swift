import AppKit
import HearingLive
import LocalModelLive
import SessionLive
import SwiftUI
import UI

/// Creates everything once, starts it, and ends it before the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let interface: GalliumInterface
    /// Nil in a test run, which reaches no server.
    let updates: Updates?

    private let composition: Composition
    private let skipsOnboarding: Bool
    private var signals: [any DispatchSourceSignal] = []

    override init() {
        let contact = SessionContact()
        let latency = Latency()
        var parts: Parts?
        var skipsOnboarding = false
        #if DEBUG
            if let test = TestRun(arguments: CommandLine.arguments) {
                do { parts = try test.parts(contact: contact) } catch { fatalError("unreadable script: \(error)") }
                skipsOnboarding = test.skipsOnboarding
            }
        #endif
        let updates = parts == nil ? Updates() : nil
        self.updates = updates
        // Nor does a test run change anything on the Mac.
        let loginItem = parts == nil ? LoginItem() : nil
        self.skipsOnboarding = skipsOnboarding
        composition = Composition(
            parts ?? .live(contact: contact, latency: latency), contact: contact, latency: latency)
        interface = composition.makeInterface(
            app: AppDetails(
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                notices: Self.notices(), login: loginItem?.details, updates: updates?.details))
        super.init()
    }

    /// Packages first, then the models that Gallium downloads.
    private static func notices() -> [LicenseNotice] {
        let packages = Bundle.main.url(forResource: "licenses", withExtension: nil)
            .flatMap { try? LicenseNotice.load(from: $0) }
        let models = ModelNotice.all.map {
            LicenseNotice(name: $0.name, license: $0.license, kind: .model, text: $0.text)
        }
        let local = LocalModelNotice.all.map {
            LicenseNotice(name: $0.name, license: $0.license, kind: .model, text: $0.text)
        }
        return (packages ?? []) + models + local
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOnSignals()
        Task {
            guard await InstanceLock.take() else { return NSApp.terminate(nil) }
            interface.start(skipsOnboarding: skipsOnboarding)
            await composition.start()
        }
    }

    /// macOS waits for the reply in a loop of its own. If quitting began in a task on the main actor, as after a restart
    /// for a permission, no other task gets onto the main actor until then. So everything happens away from it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for work in [composition.stop, { try? await Task.sleep(for: .seconds(4)) }] as [@Sendable () async -> Void] {
            // Whichever is first: something that hangs must not keep Gallium open.
            Task.detached {
                await work()
                RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                    MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
        }
        return .terminateLater
    }

    /// Without this, `kill` or a logout by signal would leave the agents running.
    private func quitOnSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            // The main queue alone woke the idle app only half a minute later.
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInteractive))
            source.setEventHandler { @Sendable in
                RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            source.resume()
            signals.append(source)
        }
    }
}
