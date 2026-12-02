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
                row("square.and.arrow.down", "macSettingsImport", "macSettingsImportHint",
                    "macSettingsImportButton", "import-configurations", action: importProfiles)
                row("square.and.arrow.up", "macSettingsExport", "macSettingsExportHint",
                    "macSettingsExportButton", "export-configurations", action: exportProfiles)
                    .disabled(available.isEmpty)
                row("rectangle.stack", "macSettingsManage", "macSettingsManageHint",
                    "macSettingsManageButton", "manage-profiles") { managing = true }
                    .disabled(available.isEmpty)
            }
            SettingsSection("macSettingsConnection") {
                HStack {
                    Image(systemName: "network").accessibilityHidden(true).frame(width: 22)
                    Picker(tr("macSettingsProfile"), selection: Binding(get: { selectedProfile }, set: { selection.tunnel = $0 })) {
                        if available.isEmpty { Text(tr("macSettingsNoProfiles")).tag(nil as TunnelContainer?) }
                        ForEach(available, id: \.self) { Text($0.name).tag(Optional($0)) }
                    }
                    .disabled(available.isEmpty)
                    .accessibilityIdentifier("connection-profile")
                }
                row("arrow.triangle.2.circlepath", "macSettingsOptions", "macSettingsOptionsHint",
                    "macSettingsConfigure", "connection-options") { editing = selectedProfile.map(EditSelection.init) }
                    .disabled(selectedProfile == nil)
            }
            SettingsSection("macSettingsDiagnostics") {
                row("list.bullet.rectangle", "macSettingsActivityLog", "macSettingsLogHint",
                    "macSettingsLogButton", "view-log", action: viewLog)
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
            ConnectionOptions(manager: manager, tunnel: selection.tunnel)
        }
        .sheet(isPresented: $managing) { ProfileRemoval(manager: manager) }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String,
                     _ actionTitle: String, _ identifier: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(title))
                Text(tr(detail)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            actionButton(tr(actionTitle), action: action)
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        let button = Button(title, action: action)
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
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = tr(title)
        self.content = content
    }
    var body: some View {
        if #available(macOS 13, *) {
            Section { content() } header: { Text(title) }
        } else {
            GroupBox(label: Text(title).font(.headline)) {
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
