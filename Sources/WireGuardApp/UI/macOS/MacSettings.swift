// SPDX-License-Identifier: MIT
import SwiftUI

final class SettingsSelection: ObservableObject {
    @Published var tunnel: TunnelContainer?
}

struct MacSettings: View {
    @ObservedObject var manager: TunnelsManager
    let importProfiles: () -> Void
    let exportProfiles: () -> Void
    let viewLog: () -> Void
    @ObservedObject var activityLog: ActivityLogAvailability

    @ObservedObject var selection: SettingsSelection
    private struct EditSelection: Identifiable {
        let tunnel: TunnelContainer
        var id: ObjectIdentifier { ObjectIdentifier(tunnel) }
    }
    @State private var editing: EditSelection?
    @State private var managing = false

    private var available: [TunnelContainer] { manager.tunnels.filter(\.isTunnelAvailableToUser) }
    private var selectedProfile: TunnelContainer? {
        selection.tunnel.flatMap { available.contains($0) ? $0 : nil } ?? available.first
    }

    var body: some View {
        SettingsForm {
            SettingsSection("macSettingsConfigurations") {
                row("square.and.arrow.down", "macSettingsImport", tr("settingsArchiveImportHint"),
                    "macSettingsImportButton", "import-configurations", action: importProfiles)
                row("square.and.arrow.up", "macSettingsExport", tr("settingsArchiveExportHint"),
                    "macSettingsExportButton", "export-configurations", action: exportProfiles)
                    .disabled(available.isEmpty)
                row("rectangle.stack", "macSettingsManage", tr("macSettingsManageHint"),
                    "macSettingsManageButton", "manage-profiles") { managing = true }
                    .disabled(available.isEmpty)
            }
            SettingsSection("macSettingsConnection") {
                row("arrow.triangle.2.circlepath", "macSettingsOptions",
                    selectedProfile.map { tr(format: "macSettingsOptionsForProfile", $0.name) } ?? tr("macSettingsNoProfiles"),
                    "macSettingsConfigure", "connection-options", detailID: "connection-options-summary") {
                    editing = selectedProfile.map(EditSelection.init)
                }.disabled(selectedProfile == nil)
            }
            SettingsSection("macSettingsDiagnostics") {
                row("list.bullet.rectangle", "macSettingsActivityLog",
                    activityLog.hasEntries ? tr("macSettingsLogHint") : tr(TunnelsManager.isPreview ? "macSettingsPreviewLogEmpty" : "macSettingsLogEmpty"),
                    "macSettingsLogButton", "view-log", enabled: activityLog.hasEntries, action: viewLog)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if TunnelsManager.isPreview {
                Label(tr("previewMode"), systemImage: "eye")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 9)
                    .background(.bar)
            }
        }
        .sheet(item: $editing) { selection in
            ConnectionOptions(manager: manager, tunnel: selection.tunnel) { self.selection.tunnel = $0 }
        }
        .sheet(isPresented: $managing) { ProfileRemoval(manager: manager) }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String,
                     _ actionTitle: String, _ identifier: String, enabled: Bool = true, detailID: String? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(title))
                Text(detail).accessibilityIdentifier(detailID ?? identifier + "-detail").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            actionButton(tr(actionTitle), action: action).disabled(!enabled)
                .accessibilityIdentifier(identifier)
        }
    }

    private static let actionTitleKeys = ["macSettingsImportButton", "macSettingsExportButton", "macSettingsManageButton",
                                          "macSettingsConfigure", "macSettingsLogButton"]

    @ViewBuilder private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            // Reserve the widest translated title, including actions outside the visible scroll area.
            ZStack {
                ForEach(Self.actionTitleKeys, id: \.self) { key in
                    Text(tr(key)).hidden().accessibilityHidden(true)
                }
                Text(title)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityLabel(title)
        if #available(macOS 26, *) {
            button.buttonStyle(.glass)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

// Grouped form styling was introduced in Ventura.
struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(macOS 13, *) {
            Form { content() }.formStyle(.grouped)
        } else {
            ScrollView { VStack(alignment: .leading, spacing: 18, content: content).padding(20) }
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    init(_ key: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: tr(key), content: content)
    }
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    private var heading: some View {
        Text(verbatim: title)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        if #available(macOS 13, *) {
            Section { content() } header: { heading }
        } else {
            GroupBox(label: heading.font(.headline)) {
                VStack(alignment: .leading, spacing: 12, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
        }
    }
}

private struct ProfileRemoval: View {
    @ObservedObject var manager: TunnelsManager
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<TunnelContainer>()
    @State private var pending = [TunnelContainer]()
    @State private var confirming = false
    @State private var removing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("macSettingsManage")).font(.title2.bold())
            Text(tr("macSettingsRemoveHint")).foregroundStyle(.secondary)
            List(manager.tunnels.filter(\.isTunnelAvailableToUser), id: \.self, selection: $selection) { tunnel in
                Label(tunnel.name, systemImage: "network").tag(tunnel)
            }
            .listStyle(.inset).accessibilityIdentifier("profile-removal-list")
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button(tr("macSettingsRemoveButton"), role: .destructive) {
                    pending = manager.tunnels.filter(selection.contains)
                    confirming = !pending.isEmpty
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button(tr("macLogButtonTitleClose")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .disabled(removing)
        .padding(20).frame(minWidth: 390, idealWidth: 450, minHeight: 300, idealHeight: 360)
        .interactiveDismissDisabled(removing)
        .alert(tr("macSettingsConfirmRemove"), isPresented: $confirming) {
            Button(tr("actionCancel"), role: .cancel) {}
            Button(tr("tunnelsListDeleteButtonTitle"), role: .destructive) {
                removing = true
                manager.removeMultiple(tunnels: pending.filter(manager.tunnels.contains)) { problem in
                    removing = false
                    selection.formIntersection(manager.tunnels)
                    error = problem?.alertText.message
                    if problem == nil { dismiss() }
                }
            }
        } message: { Text(pending.map(\.name).joined(separator: ", ")) }
    }
}
