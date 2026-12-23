import Core
import SwiftUI

/// All permissions as rows. The next one to grant stands out, granted ones step back.
struct PermissionList: View {
    let model: PermissionModel
    var relaunch: @MainActor () -> Void = { PermissionModel.relaunch() }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Permission.allCases, id: \.self) { permission in
                PermissionRow(
                    permission: permission, status: model.statuses[permission] ?? .missing,
                    isNext: model.next == permission, isRequested: model.requested == permission,
                    request: { model.request(permission, from: $0) }, relaunch: relaunch)
            }
        }
        .padding(Space.small)
        .group()
        .animation(.move, value: model.statuses)
        .animation(.move, value: model.requested)
    }
}

private struct PermissionRow: View {
    let permission: Permission
    let status: PermissionStatus
    let isNext: Bool
    let isRequested: Bool
    let request: (CGRect?) -> Void
    let relaunch: () -> Void
    @State private var place = ScreenPlace()

    var body: some View {
        HStack(alignment: .center, spacing: Space.medium) {
            mark
            VStack(alignment: .leading, spacing: 2) {
                Text(resource: permission.title).font(.system(size: 13, weight: .semibold))
                if status != .granted {
                    Text(resource: permission.reason)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isRequested, permission == .screenRecording {
                    Button(action: relaunch) { Text(ui: "permission.relaunch") }
                        .buttonStyle(.link)
                        .font(.system(size: 12, weight: .medium))
                        .tint(.amberInk)
                }
            }
            Spacer(minLength: Space.small)
            control
        }
        .padding(.horizontal, Space.small)
        .padding(.vertical, status == .granted ? 7 : 10)
        .background(
            Color.amber.opacity(isNext ? 0.13 : 0), in: .rect(cornerRadius: Radius.inGroup, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("permission.\(permission.rawValue)")
    }

    private var mark: some View {
        Image(systemName: status == .granted ? "checkmark" : permission.symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(status == .granted || isNext ? AnyShapeStyle(Color.onAmber) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 28)
            .background(status == .granted || isNext ? Color.amber : .primary.opacity(0.08), in: .circle)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var control: some View {
        switch status {
        case .granted:
            Text(ui: "permission.granted").font(.system(size: 12)).foregroundStyle(.secondary)
        case .unknown:
            Text(ui: "permission.later").font(.system(size: 12)).foregroundStyle(.secondary)
        case .missing:
            Button {
                request(place.frame)
            } label: {
                Text(ui: isRequested ? "permission.again" : "permission.grant")
            }
            .buttonStyle(CapsuleButtonStyle(kind: isNext ? .primary : .secondary))
            .background(ScreenPlaceReader(place: place))
            .accessibilityLabel(Text(ui: "permission.grant.label \(permission.title.string)"))
        }
    }
}

/// Where a view is on the screen, so that the helper panel can fly from the button to System Settings.
@MainActor
private final class ScreenPlace {
    weak var view: NSView?

    var frame: CGRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

private struct ScreenPlaceReader: NSViewRepresentable {
    let place: ScreenPlace

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        place.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}
