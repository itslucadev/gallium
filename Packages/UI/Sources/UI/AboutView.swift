import SwiftUI

/// Version, copyright and the licenses of everything Gallium contains.
public struct AboutView: View {
    public static let windowID = "about"

    private let version: String
    private let notices: [LicenseNotice]
    @State private var selection: LicenseNotice.ID?

    public init(version: String, notices: [LicenseNotice]) {
        self.version = version
        self.notices = notices
        _selection = State(initialValue: notices.first?.id)
    }

    /// Title for the window that shows this view.
    public static var title: Text { Text("about.title", bundle: .module) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "Gallium").font(.largeTitle.bold())
                Text("about.version \(version)", bundle: .module)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("about.version")
                Text("about.license", bundle: .module)
            }
            VStack(alignment: .leading, spacing: 8) {
                Picker(selection: $selection) {
                    ForEach(notices) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                } label: {
                    Text("about.licenses", bundle: .module)
                }
                .fixedSize()
                .accessibilityIdentifier("about.licenses")
                ScrollView {
                    Text(verbatim: notices.first { $0.id == selection }?.text ?? "")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
    }
}
