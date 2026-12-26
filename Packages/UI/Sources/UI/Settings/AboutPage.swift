import AppKit
import SwiftUI

/// Version, links, updates and the licenses of everything Gallium contains.
struct AboutPage: View {
    let app: AppDetails
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                ForEach(ProjectLink.all) { row($0) }
            } header: {
                // In the header, because a form draws a box around everything else.
                VStack(alignment: .leading, spacing: Space.large) {
                    identity
                    Text(ui: "about.links")
                }
            }
            if let updates = app.updates { UpdatesSection(updates: updates) }
            if !app.notices.isEmpty { licenses }
        }
    }

    private var identity: some View {
        VStack(spacing: 2) {
            Image(nsImage: app.icon ?? NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(verbatim: "Gallium").font(.system(size: 22, weight: .semibold)).foregroundStyle(.primary)
            Text(ui: "about.version \(app.version)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .accessibilityIdentifier("about.version")
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, Space.small)
    }

    private func row(_ link: ProjectLink) -> some View {
        Button {
            if let address = URL(string: link.address) { openURL(address) }
        } label: {
            HStack(spacing: 10) {
                link.icon.frame(width: 20)
                Text(resource: link.title)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("about.\(link.id)")
    }

    private var licenses: some View {
        Section {
            if let notice = app.notices.first(where: { $0.kind == .gallium }) {
                NavigationLink(value: LicensePage.notice(notice)) { LicenseRow(notice: notice) }
                    .accessibilityIdentifier("about.license")
            }
            NavigationLink(value: LicensePage.list) { Text(ui: "about.licenses") }
                .accessibilityIdentifier("about.licenses")
        } header: {
            Text(ui: "about.licenses.header")
        }
    }
}

/// A place on the web that belongs to Gallium or its developer.
struct ProjectLink: Identifiable {
    enum Icon {
        case symbol(String)
        case mark(BrandMark)
    }

    let id: String
    let title: LocalizedStringResource
    let mark: Icon
    let address: String

    /// One color and no tile, so that the names stay in front.
    @ViewBuilder var icon: some View {
        switch mark {
        case .symbol(let name): Image(systemName: name).font(.system(size: 14)).accessibilityHidden(true)
        case .mark(let mark): mark
        }
    }

    static var all: [ProjectLink] {
        [
            ProjectLink(
                id: "github", title: .ui("about.github"), mark: .mark(.github),
                address: "https://github.com/itslucadev/gallium"),
            ProjectLink(
                id: "website", title: .ui("about.website"), mark: .symbol("globe"), address: "https://lucabecker.dev"),
            ProjectLink(id: "x", title: .ui("about.x"), mark: .mark(.x), address: "https://x.com/itslucadev"),
            ProjectLink(
                id: "linkedin", title: .ui("about.linkedin"), mark: .mark(.linkedIn),
                address: "https://www.linkedin.com/in/luca-becker-10a736231/"),
        ]
    }
}

private struct UpdatesSection: View {
    let updates: AppDetails.Updates

    var body: some View {
        Section {
            LabeledContent {
                Button(action: updates.check) { Text(ui: "about.updates.check") }
                    .disabled(!updates.canCheck())
                    .accessibilityIdentifier("about.updates.check")
            } label: {
                Text(ui: "about.updates.find")
            }
            SettingsToggle(title: .ui("settings.updates.automatic"), isOn: updates.checksAutomatically)
                .accessibilityIdentifier("settings.updates")
        } header: {
            Text(ui: "settings.updates")
        }
    }
}

/// Where the about page leads.
enum LicensePage: Hashable {
    case list
    case notice(LicenseNotice)
}

/// Everything that is not Gallium itself.
struct LicenseList: View {
    let notices: [LicenseNotice]

    var body: some View {
        Form {
            group(.component, title: .ui("about.licenses.packages"))
            group(.model, title: .ui("about.licenses.models"))
        }
        .formStyle(.grouped)
        .navigationTitle(LocalizedStringResource.ui("about.licenses").string)
    }

    @ViewBuilder private func group(_ kind: LicenseNotice.Kind, title: LocalizedStringResource) -> some View {
        let members = notices.filter { $0.kind == kind }
        if !members.isEmpty {
            Section {
                ForEach(members) { notice in
                    NavigationLink(value: LicensePage.notice(notice)) { LicenseRow(notice: notice) }
                        .accessibilityIdentifier("about.licenses.\(notice.name)")
                }
            } header: {
                Text(resource: title)
            }
        }
    }
}

private struct LicenseRow: View {
    let notice: LicenseNotice

    var body: some View {
        LabeledContent {
            Text(verbatim: notice.license)
        } label: {
            Text(verbatim: notice.name)
        }
    }
}

struct LicenseText: View {
    let notice: LicenseNotice

    var body: some View {
        ScrollView {
            Text(verbatim: notice.text)
                // Small enough for the 80 columns these texts are set in.
                .font(.system(size: 9.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.large)
        }
        .navigationTitle(notice.name)
    }
}
