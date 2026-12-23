import AppKit
import SessionLive
import SwiftUI
import UI

/// Creates everything once, starts it, and ends it before the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let interface: GalliumInterface
    /// Both nil in a test run, which changes nothing on the Mac and reaches no server.
    let updates: Updates?
    let loginItem: LoginItem?

    private let composition: Composition
    private let skipsOnboarding: Bool
    #if DEBUG
        private var testRequests: TestRequests?
    #endif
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
        let isTestRun = parts != nil
        let updates = !isTestRun ? Updates() : nil
        self.updates = updates
        loginItem = !isTestRun ? LoginItem() : nil
        self.skipsOnboarding = skipsOnboarding
        composition = Composition(
            parts ?? .live(contact: contact, latency: latency), contact: contact, latency: latency)
        interface = composition.makeInterface(
            checksForUpdates: updates.flatMap { updates in
                guard updates.isAvailable else { return nil }
                return Binding {
                    updates.checksAutomatically
                } set: {
                    updates.checksAutomatically = $0
                }
            })
        super.init()
        #if DEBUG
            if isTestRun { testRequests = TestRequests(session: interface.session) }
        #endif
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
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signals.append(source)
        }
    }
}
