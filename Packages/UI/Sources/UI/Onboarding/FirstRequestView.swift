import Core
import Session
import SwiftUI

/// The first real request, spoken, with Gallium's answer. Typing is there for those who cannot or do not want to speak.
struct FirstRequestView: View {
    let model: OnboardingModel
    let talkKeys: String
    @State private var isTyping = false
    @FocusState private var isFocused: Bool

    private var snapshot: SessionSnapshot { model.session.snapshot }
    private var needsKey: Bool { model.setup.choices.listening == .whileKeyHeld }
    private var mayListen: Bool { model.permissions.statuses[.microphone] == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            if !model.permissions.canAct { note("first.noPermission") }
            if mayListen { speaking } else { microphone }
            if isTyping { typing }
            if !snapshot.entries.isEmpty || ![.idle, .listening].contains(snapshot.state) { answer }
            if !isTyping {
                Button {
                    isTyping = true
                    isFocused = true
                } label: {
                    Text(ui: "first.type")
                }
                .buttonStyle(.quiet)
                .padding(.leading, -Space.small)
                .accessibilityIdentifier("onboarding.type")
            }
        }
        .animation(.move, value: isTyping)
        .animation(.move, value: mayListen)
    }

    // MARK: Speaking

    private var speaking: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            HStack(spacing: Space.small) {
                if needsKey { KeyCaps(name: talkKeys, isDown: snapshot.state == .listening) }
                Text(resource: instruction)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            VStack(alignment: .leading, spacing: Space.hair) {
                // What is being said takes the place of what could be said.
                Text(verbatim: heard ?? example)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(heard == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.amberInk))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.heard")
                if heard == nil {
                    Text(ui: "first.or \(LocalizedStringResource.ui("first.example.2").string)")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
        .animation(.touch, value: snapshot.state)
    }

    private var example: String {
        LocalizedStringResource.ui("first.quote \(LocalizedStringResource.ui("first.example.1").string)").string
    }

    private var heard: String? { snapshot.heard.flatMap { $0.isEmpty ? nil : $0 } }

    private var instruction: LocalizedStringResource {
        if snapshot.state == .listening { return needsKey ? .ui("first.letGo") : .ui("status.listening") }
        return switch snapshot.hearing {
        case .off where snapshot.switches.micOff: .ui("first.micOff")
        case .starting, .off: .ui("first.starting")
        case .preparing(let progress): .ui("status.preparing \(Int((progress * 100).rounded()))")
        case .noMicrophone, .failed: .ui("status.cannotHear")
        case .ready: needsKey ? .ui("first.hold") : .ui("first.say")
        }
    }

    private var microphone: some View {
        HStack(spacing: Space.medium) {
            note("first.noMicrophone")
            Spacer(minLength: 0)
            Button {
                model.permissions.request(.microphone)
            } label: {
                Text(ui: "permission.grant")
            }
            .buttonStyle(.primary)
        }
        .padding(Space.large)
        .group()
    }

    // MARK: Typing

    private var typing: some View {
        @Bindable var session = model.session
        return HStack(spacing: Space.small) {
            TextField(text: $session.draft) { Text(ui: "first.prompt") }
                .focused($isFocused)
                .modifier(FieldFrame(isFocused: isFocused))
                .onSubmit { session.submitDraft() }
                .accessibilityIdentifier("onboarding.request")
            Button {
                session.submitDraft()
            } label: {
                Text(ui: "pill.send")
            }
            .buttonStyle(.secondary)
            .disabled(session.draft.isEmpty)
        }
    }

    // MARK: The answer

    private var answer: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            let status = PillStatus(snapshot)
            if status.tone != .invitation, status.tone != .transcript {
                Text(verbatim: status.text).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.amberInk)
            }
            if let request = model.session.latestRequest {
                Text(verbatim: request).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            if snapshot.confirmation != nil {
                Text(ui: "first.confirm").font(.system(size: 13))
            } else if let problem = snapshot.problem {
                Text(resource: problem.message).font(.system(size: 13))
            } else if let answer = model.session.latestAnswer {
                MarkdownText(answer)
            }
        }
        .padding(Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .group()
    }

    private func note(_ text: String.LocalizationValue) -> some View {
        Label {
            Text(ui: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle.fill").foregroundStyle(Color.amberInk)
        }
        .font(.system(size: 12, weight: .medium))
    }
}

/// A shortcut drawn as keys, which light up while Gallium listens.
private struct KeyCaps: View {
    let name: String
    let isDown: Bool

    var body: some View {
        HStack(spacing: Space.hair) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(verbatim: key)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isDown ? Color.onAmber : .primary)
                    .padding(.horizontal, key.count > 1 ? 14 : 0)
                    .frame(minWidth: 30)
                    .frame(height: 30)
                    .background(
                        isDown ? Color.amber : Color.primary.opacity(0.08),
                        in: .rect(cornerRadius: 7, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    }
                    .offset(y: isDown ? 1 : 0)
            }
        }
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: name))
    }

    /// Every modifier is one character, the rest is one key.
    private var keys: [String] {
        let modifiers = name.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = name.dropFirst(modifiers.count).trimmingCharacters(in: .whitespaces)
        return modifiers.map(String.init) + (key.isEmpty ? [] : [key])
    }
}
