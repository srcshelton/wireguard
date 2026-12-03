// SPDX-License-Identifier: MIT
import SwiftUI

struct ProfileRemoval: View {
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
