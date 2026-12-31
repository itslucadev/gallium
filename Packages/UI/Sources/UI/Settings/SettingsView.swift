import SwiftUI

/// Everything the user can change, one page per section.
struct SettingsView: View {
    static let size = CGSize(width: 810, height: 660)

    @Bindable var place: SettingsPlace
    let session: SessionModel
    let setup: SetupModel
    let localModel: LocalModelSetup
    let speechModels: SpeechModelSetup
    let permissions: PermissionModel
    let enrollment: EnrollmentModel
    let hotkeys: HotkeyCenter
    var app = AppDetails()
    var startOnboarding: () -> Void = {}
    /// Only pictures for review show the texts of the data rows at once.
    var isDataOpen = false

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(section: $place.section)
                .toolbar(removing: .sidebarToggle)
                .frame(minWidth: 220)
                .navigationSplitViewColumnWidth(220)
        } detail: {
            NavigationStack(path: $place.path) {
                page
                    .formStyle(.grouped)
                    // As a string: the title bar would look a resource up in the language of the Mac.
                    .navigationTitle(place.section.title.string)
                    .navigationDestination(for: LicensePage.self) { page in
                        switch page {
                        case .list: LicenseList(notices: app.notices)
                        case .notice(let notice): LicenseText(notice: notice)
                        }
                    }
            }
        }
        .frame(minWidth: Self.size.width, maxWidth: Self.size.width, minHeight: 420)
    }

    @ViewBuilder private var page: some View {
        switch place.section {
        case .general: GeneralPage(setup: setup, login: app.login, startOnboarding: startOnboarding)
        case .listening:
            ListeningPage(
                session: session, setup: setup, speechModels: speechModels, enrollment: enrollment, hotkeys: hotkeys)
        case .voice: VoicePage(session: session, setup: setup, hotkeys: hotkeys)
        case .model: ModelPage(setup: setup, localModel: localModel)
        case .privacy: PrivacyPage(setup: setup, permissions: permissions, isDataOpen: isDataOpen)
        case .about: AboutPage(app: app)
        }
    }
}

/// The sections as buttons of their own: a system list fills its selection with the accent and leaves no gaps.
/// The glass behind them is the system's, from `NavigationSplitView`.
struct SettingsSidebar: View {
    @Binding var section: SettingsSection
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: Space.hair) {
            ForEach(SettingsSection.allCases.filter { $0 != .about }) { row($0) }
            Spacer(minLength: Space.large)
            row(.about)
        }
        .padding(10)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        // Otherwise a key field on the page takes the focus.
        .onAppear { isFocused = true }
        .onMoveCommand { if let next = section.neighbor($0) { section = next } }
        .accessibilityElement(children: .contain)
    }

    private func row(_ item: SettingsSection) -> some View {
        Button {
            section = item
            isFocused = true
        } label: {
            HStack(spacing: 9) {
                item.tile
                Text(resource: item.title).foregroundStyle(.primary.opacity(0.78))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 36)
            .background(.primary.opacity(section == item ? 0.06 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(section == item ? .isSelected : [])
        .accessibilityIdentifier("settings.\(item.rawValue)")
    }
}
