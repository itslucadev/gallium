import AppKit
import SwiftUI

/// Tells whether it is light or dark behind Gallium's own window. Small pieces of Liquid Glass find that out by
/// themselves and change the appearance of what lies on them, so this is one that nobody can see. Large pieces, such as
/// cards, keep the appearance they are given and would stay light on a dark screen.
struct BackdropProbe: View {
    let changed: (ColorScheme) -> Void

    var body: some View {
        Reader(changed: changed)
            .frame(width: PillMetrics.height, height: PillMetrics.height)
            .glassEffect(.regular, in: .circle)
            // The system leaves out what is fully transparent.
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Reader: NSViewRepresentable {
        let changed: (ColorScheme) -> Void

        func makeNSView(context: Context) -> ReaderView { ReaderView() }
        func updateNSView(_ view: ReaderView, context: Context) { view.changed = changed }
    }

    final class ReaderView: NSView {
        var changed: (ColorScheme) -> Void = { _ in }
        private var last: ColorScheme?

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            // Not during the update of the views that led here.
            Task { [weak self] in self?.tell() }
        }

        private func tell() {
            let scheme: ColorScheme =
                effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
            guard scheme != last else { return }
            last = scheme
            changed(scheme)
        }
    }
}
