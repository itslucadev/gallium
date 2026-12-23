import Core
import SwiftUI

/// Shows what Gallium does with a drawn desktop. Needs no permission, key or network, and touches nothing.
struct DryRunView: View {
    /// One moment of the story.
    struct Scene: Equatable {
        let state: AppState
        let status: String.LocalizationValue
        let seconds: Double
        /// In a stage of 1 by 1.
        let pointer: CGPoint
        var showsNote = false
        var letters = 0.0
        var isPressed = false

        static let all: [Scene] = [
            Scene(state: .listening, status: "dryRun.request", seconds: 2.2, pointer: CGPoint(x: 0.82, y: 0.72)),
            Scene(state: .thinking, status: "status.thinking", seconds: 1.1, pointer: CGPoint(x: 0.82, y: 0.72)),
            Scene(state: .working, status: "dryRun.open", seconds: 1.0, pointer: CGPoint(x: 0.5, y: 0.93)),
            Scene(
                state: .working, status: "dryRun.open", seconds: 0.5, pointer: CGPoint(x: 0.5, y: 0.93),
                isPressed: true),
            Scene(
                state: .working, status: "step.type", seconds: 2.0, pointer: CGPoint(x: 0.68, y: 0.60),
                showsNote: true, letters: 1),
            Scene(
                state: .done, status: "dryRun.done", seconds: 0, pointer: CGPoint(x: 0.68, y: 0.60), showsNote: true,
                letters: 1),
        ]
    }

    @State private var index: Int
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(index: Int = 0) {
        _index = State(initialValue: index)
    }

    var body: some View {
        let scene = Scene.all[index]
        VStack(alignment: .leading, spacing: Space.medium) {
            GeometryReader { space in stage(scene, space.size) }
                .frame(height: 266)
                .clipShape(.rect(cornerRadius: Radius.group, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.group, style: .continuous)
                        .strokeBorder(.primary.opacity(0.10), lineWidth: 1)
                }
                .accessibilityElement()
                .accessibilityLabel(Text(ui: "dryRun.description"))
                .accessibilityValue(Text(ui: scene.status))
            Button {
                index = 0
                run += 1
            } label: {
                Label {
                    Text(ui: "dryRun.again")
                } icon: {
                    Image(systemName: "arrow.counterclockwise")
                }
            }
            .buttonStyle(.secondary)
            .opacity(scene.state == .done ? 1 : 0)
            .disabled(scene.state != .done)
        }
        .task(id: run) { await play() }
    }

    private func play() async {
        while index < Scene.all.count - 1 {
            guard (try? await Task.sleep(for: .seconds(Scene.all[index].seconds))) != nil else { return }
            withAnimation(reducesMotion ? nil : .spring(response: 0.7, dampingFraction: 0.88)) { index += 1 }
        }
    }

    private func stage(_ scene: Scene, _ size: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(.sRGB, red: 0.99, green: 0.86, blue: 0.68), Color(.sRGB, red: 0.86, green: 0.70, blue: 0.62),
                    Color(.sRGB, red: 0.45, green: 0.42, blue: 0.55),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            note(scene)
                .frame(width: size.width * 0.56, height: 132)
                .scaleEffect(scene.showsNote ? 1 : 0.7, anchor: .bottom)
                .opacity(scene.showsNote ? 1 : 0)
                .position(x: size.width * 0.5, y: size.height * 0.51)
            dock(scene).position(x: size.width * 0.5, y: size.height * 0.90)
            pill(scene).position(x: size.width * 0.5, y: 30)
            pointer(scene).position(x: size.width * scene.pointer.x + 6, y: size.height * scene.pointer.y + 8)
        }
        // The drawn desktop looks the same in light and dark.
        .environment(\.colorScheme, .light)
    }

    private func pill(_ scene: Scene) -> some View {
        HStack(spacing: Space.small) {
            OrbView(state: scene.state, size: 20).frame(width: 24, height: 24)
            Text(ui: scene.status).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .contentTransition(.opacity)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(height: 34)
        .background(.white.opacity(0.92), in: .capsule)
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private func note(_ scene: Scene) -> some View {
        let text = LocalizedStringResource.ui("dryRun.note").string
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(.black.opacity(0.14)).frame(width: 8, height: 8) }
                Spacer()
            }
            .padding(10)
            VStack(alignment: .leading, spacing: 6) {
                Text(ui: "dryRun.note.title").font(.system(size: 14, weight: .semibold))
                TypedText(text: text, share: scene.letters).font(.system(size: 12))
            }
            .padding(.horizontal, Space.large)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: .rect(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private func dock(_ scene: Scene) -> some View {
        HStack(spacing: 8) {
            ForEach(["safari", "note.text", "envelope.fill"], id: \.self) { symbol in
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(symbol == "note.text" ? Color.onAmber : .black.opacity(0.55))
                    .frame(width: 32, height: 32)
                    .background(
                        symbol == "note.text" ? Color.amber : .white, in: .rect(cornerRadius: 8, style: .continuous)
                    )
                    .scaleEffect(symbol == "note.text" && scene.isPressed ? 0.88 : 1)
            }
        }
        .padding(6)
        .background(.white.opacity(0.45), in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func pointer(_ scene: Scene) -> some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 21, weight: .bold))
            .foregroundStyle(Color.amber)
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            .scaleEffect(scene.isPressed ? 0.84 : 1)
    }
}

/// Text that appears letter by letter as `share` is animated from 0 to 1.
private struct TypedText: View, @MainActor Animatable {
    let text: String
    var share: Double

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        Text(verbatim: String(text.prefix(Int((Double(text.count) * min(max(share, 0), 1)).rounded()))))
    }
}
