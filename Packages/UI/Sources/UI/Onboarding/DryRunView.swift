import AppKit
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
        var pointer = CGPoint(x: 0.86, y: 0.62)
        /// How much of the request the user has said, from 0 to 1. Nil while the bubble is not there.
        var said: Double?
        var showsNote = false
        var letters = 0.0
        var isPressed = false
        /// Speaking and typing go evenly, everything else moves with a spring.
        var isEven = false

        static let all: [Scene] = [
            Scene(state: .listening, status: "status.listening", seconds: 0.5, said: 0),
            Scene(state: .listening, status: "status.listening", seconds: 3.0, said: 1, isEven: true),
            Scene(state: .thinking, status: "status.thinking", seconds: 1.1, said: 1),
            Scene(state: .working, status: "dryRun.open", seconds: 0.9, pointer: onNotes, said: 1),
            Scene(state: .working, status: "dryRun.open", seconds: 0.35, pointer: onNotes, isPressed: true),
            Scene(state: .working, status: "dryRun.open", seconds: 0.6, pointer: inNote, showsNote: true),
            Scene(
                state: .working, status: "step.type", seconds: 2.0, pointer: inNote, showsNote: true, letters: 1,
                isEven: true),
            Scene(state: .done, status: "dryRun.done", seconds: 0, pointer: inNote, showsNote: true, letters: 1),
        ]

        private static let inNote = CGPoint(x: 0.70, y: 0.56)
        private static let onNotes = CGPoint(x: 0.5 + Dock.offset(of: .notes) / DryRunView.width, y: 0.885)
    }

    /// Width of the stage beside the orb.
    fileprivate nonisolated static let width: CGFloat = 488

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
            let next = Scene.all[index + 1]
            let animation: Animation =
                next.isEven ? .linear(duration: next.seconds * 0.85) : .spring(response: 0.6, dampingFraction: 0.86)
            withAnimation(reducesMotion ? nil : animation) { index += 1 }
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
            Dock(opened: scene.showsNote || scene.isPressed ? .notes : nil, isPressed: scene.isPressed)
                .position(x: size.width * 0.5, y: size.height - 32)
            if let said = scene.said {
                SpeechBubble(text: LocalizedStringResource.ui("dryRun.request").string, share: said)
                    .position(x: size.width * 0.5, y: size.height * 0.42)
                    .transition(.scale(scale: 0.86, anchor: .bottomTrailing).combined(with: .opacity))
            }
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

    private func pointer(_ scene: Scene) -> some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 21, weight: .bold))
            .foregroundStyle(Color.amber)
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            .scaleEffect(scene.isPressed ? 0.84 : 1)
    }
}

/// What the user says, appearing word by word.
private struct SpeechBubble: View, @MainActor Animatable {
    let text: String
    var share: Double

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        let words = text.split(separator: " ")
        let count = Int((Double(words.count) * min(max(share, 0), 1)).rounded(.up))
        // The whole text keeps the place, so that the bubble does not grow with every word.
        line(text).hidden()
            .overlay(alignment: .topLeading) { line(words.prefix(count).joined(separator: " ")) }
            .frame(maxWidth: 280, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(BubbleShape().fill(.white).shadow(color: .black.opacity(0.16), radius: 12, y: 5))
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 15, weight: .medium)).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Rounded, with a tail that points to the one who speaks: the user in front of the screen.
private struct BubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.maxX - 44
        var tail = Path()
        tail.move(to: CGPoint(x: x - 18, y: rect.maxY - 2))
        tail.addQuadCurve(to: CGPoint(x: x + 13, y: rect.maxY + 14), control: CGPoint(x: x - 4, y: rect.maxY + 10))
        tail.addQuadCurve(to: CGPoint(x: x + 8, y: rect.maxY - 2), control: CGPoint(x: x + 5, y: rect.maxY + 7))
        tail.closeSubpath()
        return Path(roundedRect: rect, cornerRadius: 20, style: .continuous).union(tail)
    }
}

/// The Dock with the icons of the apps on this Mac.
private struct Dock: View {
    enum App: String, CaseIterable {
        case finder = "/System/Library/CoreServices/Finder.app"
        case safari = "/Applications/Safari.app"
        case messages = "/System/Applications/Messages.app"
        case mail = "/System/Applications/Mail.app"
        case calendar = "/System/Applications/Calendar.app"
        case notes = "/System/Applications/Notes.app"
        case photos = "/System/Applications/Photos.app"
        case music = "/System/Applications/Music.app"
        case settings = "/System/Applications/System Settings.app"

        @MainActor var icon: NSImage {
            // Safari is only a link there, and the icon of a link has an arrow on it.
            NSWorkspace.shared.icon(forFile: URL(filePath: rawValue).resolvingSymlinksInPath().path)
        }
    }

    private nonisolated static let edge: CGFloat = 36
    private nonisolated static let gap: CGFloat = 3
    /// Line and its distances, before the Trash.
    private nonisolated static let divider: CGFloat = 11

    /// From the middle of the Dock to the middle of an icon.
    nonisolated static func offset(of app: App) -> CGFloat {
        let count = CGFloat(App.allCases.count)
        let width = (count + 1) * edge + (count + 1) * gap + divider
        return CGFloat(App.allCases.firstIndex(of: app) ?? 0) * (edge + gap) + edge / 2 - width / 2
    }

    let opened: App?
    let isPressed: Bool

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(App.allCases, id: \.self) { app in
                icon(app.icon)
                    .brightness(app == opened && isPressed ? -0.25 : 0)
                    .overlay(alignment: .bottom) {
                        Circle().fill(.black.opacity(0.65)).frame(width: 3, height: 3).offset(y: 4)
                            .opacity(app == .finder || app == opened ? 1 : 0)
                    }
            }
            Rectangle().fill(.black.opacity(0.18)).frame(width: 1, height: 30)
                .frame(width: Self.divider)
            icon(NSImage(named: NSImage.trashEmptyName) ?? NSImage())
        }
        .padding(.horizontal, 7)
        .padding(.top, 5)
        .padding(.bottom, 7)
        .background(.white.opacity(0.38), in: .rect(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.55), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private func icon(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).frame(width: Self.edge, height: Self.edge)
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
