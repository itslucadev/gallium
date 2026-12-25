import AppKit
import Session
import SwiftUI
import Testing

@testable import UI

/// Clicks sent to the window itself, the way the system delivers them.
@MainActor
struct PanelClickTests {
    @Test func aClickOnTheOrbOpensTheFieldAndTakesTheKeyboard() async throws {
        let (_, model) = await session(showing: SessionSnapshot())
        var taken = 0
        let controller = PillPanelController { _ in
            PillView(model: model, keyboard: PillKeyboard(take: { taken += 1 }))
        }
        let panel = controller.panel
        // SwiftUI handles clicks only in a window that is on the screen. Nobody sees this one or can click it.
        _ = NSApplication.shared
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        controller.show()
        #expect(await eventually { panel.frame.width > PillMetrics.height })
        try await Task.sleep(for: .milliseconds(100))

        let middle = CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(60))
        }
        #expect(await eventually { taken == 1 })
        #expect(await eventually { panel.frame.width > PillMetrics.typingWidth })
    }

    @Test func theLineHangsBelowTheOrbWhichStaysWhereItIs() {
        func size(line: Bool, switches: Bool) -> CGSize {
            let layout = PillLayout(showsLine: line, showsSwitches: switches) {
                Color.clear
            } line: {
                Color.clear.frame(width: PillMetrics.typingWidth)
            } microphone: {
                Color.clear
            } voice: {
                Color.clear
            }
            return NSHostingView(rootView: layout).fittingSize
        }
        let orb = PillMetrics.height
        let switches = 2 * (PillMetrics.drop + PillMetrics.gap)
        #expect(size(line: false, switches: false) == CGSize(width: orb, height: orb))
        #expect(size(line: false, switches: true) == CGSize(width: orb + switches, height: orb))
        // As wide as the line alone: nothing is beside the orb that could push it away from the middle.
        #expect(
            size(line: true, switches: false)
                == CGSize(width: PillMetrics.typingWidth, height: orb + PillMetrics.drop))
        #expect(
            size(line: true, switches: true)
                == CGSize(width: PillMetrics.typingWidth, height: orb + PillMetrics.drop))
    }
}
