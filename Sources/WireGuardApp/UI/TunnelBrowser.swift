// SPDX-License-Identifier: MIT
import SwiftUI
import NetworkExtension

/// Shares the selection and editor across window sizes. Advanced tools use the same manager.
struct TunnelBrowser: View {
    @ObservedObject var manager: TunnelsManager
    let showTools: () -> Void
    @State private var selection: TunnelContainer?
    @State private var draft: Draft?
    @State private var message: String?
    @State private var confirmingDelete = false

    private struct Draft: Identifiable {
        let id = UUID()
        let tunnel: TunnelContainer?
        let original: TunnelConfiguration?
        let name: String
        let text: String
    }

    // Erase the availability-dependent navigation type at the boundary so
    // Monterey and iOS 15 never instantiate NavigationSplitView metadata.
    private var navigation: AnyView {
        if #available(iOS 16, macOS 13, *) {
            return AnyView(NavigationSplitView {
                List(manager.tunnels, id: \.self, selection: $selection) { tunnel in
                    NavigationLink(value: tunnel) { Text(tunnel.name) }
                        .accessibilityIdentifier("profile-" + tunnel.name)
                }
                .navigationTitle(title)
                .toolbar { tools }
            } detail: { detail })
        }
        return AnyView(NavigationView {
            List(manager.tunnels, id: \.self) { tunnel in
                NavigationLink(tag: tunnel, selection: $selection) {
                    inspector(tunnel)
                } label: { Text(tunnel.name) }
            }
            .navigationTitle(title)
            .toolbar { tools }
            Text(tr("selectTunnel"))
        })
    }

    var body: some View {
        navigation
        .sheet(item: $draft) { draft in
            ConfigurationEditor(manager: manager, tunnel: draft.tunnel, original: draft.original, name: draft.name, configuration: draft.text) { tunnel in
                selection = tunnel
                self.draft = nil
            }
        }
        .alert(tr("alertSystemErrorOnModifyTunnelTitle"), isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) { Button("OK") {} } message: { Text(message ?? "") }
        .confirmationDialog(tr("tunnelsListDeleteButtonTitle"), isPresented: $confirmingDelete, presenting: selection) { tunnel in
            Button(tr("tunnelsListDeleteButtonTitle"), role: .destructive) {
                manager.remove(tunnel: tunnel) { error in
                    if let error = error { message = error.alertText.message } else { selection = nil }
                }
            }.accessibilityIdentifier("confirm-remove-profile")
        } message: { Text($0.name) }
    }

    private var title: String { tr(TunnelsManager.isPreview ? "previewMode" : "tunnelsListTitle") }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                guard let key = PrivateKey.generate() else { message = tr("randomSourceUnavailable"); return }
                draft = Draft(tunnel: nil, original: nil, name: "", text: "[Interface]\nPrivateKey = \(key.base64Key)\n")
            } label: { Label(tr("tunnelsListCenteredAddTunnelButtonTitle"), systemImage: "plus") }
            .keyboardShortcut("n")
            Button(action: showTools) { Label(tr("tunnelTools"), systemImage: "slider.horizontal.3") }
        }
    }

    @ViewBuilder private var detail: some View {
        if let tunnel = selection, manager.tunnels.contains(tunnel) { inspector(tunnel) }
        else { Text(tr("selectTunnel")).foregroundStyle(.secondary) }
    }

    private func inspector(_ tunnel: TunnelContainer) -> some View {
        TunnelInspector(manager: manager, tunnel: tunnel, edit: {
            let open = {
                guard let config = tunnel.tunnelConfiguration else { message = tr("configurationUnavailable"); return }
                draft = Draft(tunnel: tunnel, original: config, name: tunnel.name, text: config.asWgQuickConfig())
            }
            if TunnelsManager.isPreview { open() }
            else { PrivateDataConfirmation.confirmAccess(to: tr("macViewPrivateData"), open) }
        }, remove: { confirmingDelete = true }, report: { message = $0.alertText.message })
        .id(ObjectIdentifier(tunnel))
    }
}

private struct TunnelInspector: View {
    @ObservedObject var manager: TunnelsManager
    let tunnel: TunnelContainer
    let edit: () -> Void
    let remove: () -> Void
    let report: (TunnelsManagerError) -> Void
    @State private var onDemandEnabled = false
    @State private var status = TunnelStatus.inactive

    var body: some View {
        Form {
            Section {
                if TunnelsManager.isPreview { Text(tr("previewMode")).font(.headline) }
                Text(tr("tunnelStatus" + status.debugDescription.capitalized))
                Button(tr(status == .inactive ? "macToggleStatusButtonActivate" : "macToggleStatusButtonDeactivate")) {
                    if status == .inactive { manager.startActivation(of: tunnel) }
                    else { manager.startDeactivation(of: tunnel) }
                }.disabled(!available || (status != .inactive && status != .active) || onDemandEnabled)
            }
            if available && tunnel.hasOnDemandRules {
                Toggle(tr("tunnelSectionTitleOnDemand"), isOn: Binding(get: { onDemandEnabled }, set: { value in
                    manager.setOnDemandEnabled(value, on: tunnel) { error in
                        if let error { report(error) }
                    }
                }))
            }
            if available, let config = tunnel.tunnelConfiguration {
                Section(tr("tunnelSectionTitleInterface")) {
                    ForEach(config.interface.addresses.indices, id: \.self) { i in
                        Text(config.interface.addresses[i].stringRepresentation)
                    }
                    if !config.interface.dns.isEmpty {
                        Text(tr(format: "dnsServersList", config.interface.dns.map(\.stringRepresentation).joined(separator: ", ")))
                    }
                    if !config.interface.dnsSearch.isEmpty {
                        Text(tr(format: "dnsSearchList", config.interface.dnsSearch.joined(separator: ", ")))
                    }
                    if !config.interface.dnsMatchDomains.isEmpty {
                        Text(tr(format: "dnsMatchList", config.interface.dnsMatchDomains.map { $0.stringRepresentation }.joined(separator: ", ")))
                    }
                }
                ForEach(config.peers.indices, id: \.self) { i in
                    Section(tr("tunnelSectionTitlePeer")) {
                        Text(config.peers[i].publicKey.base64Key).font(.body.monospaced())
                        if let endpoint = config.peers[i].endpoint { Text(endpoint.stringRepresentation) }
                    }
                }
                Button(tr("macButtonEdit"), action: edit).keyboardShortcut("e")
            } else { Text(tr("configurationUnavailable")) }
            Button(tr("tunnelsListDeleteButtonTitle"), role: .destructive, action: remove).disabled(!available)
        }
        .padding()
        .navigationTitle(tunnel.name)
        .onReceive(tunnel.publisher(for: \.isActivateOnDemandEnabled)) { onDemandEnabled = $0 }
        .onReceive(tunnel.publisher(for: \.status)) { status = $0 }
    }

    private var available: Bool {
        #if os(macOS)
        return tunnel.isTunnelAvailableToUser
        #else
        return true
        #endif
    }
}

private struct ConfigurationEditor: View {
    let manager: TunnelsManager
    let tunnel: TunnelContainer?
    let original: TunnelConfiguration?
    @State var name: String
    @State var configuration: String
    let saved: (TunnelContainer) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading) {
            TextField(tr("tunnelInterfaceName"), text: $name)
                .focused($nameFocused)
                .accessibilityIdentifier("configuration-name")
            TextEditor(text: $configuration)
                .font(.body.monospaced()).disableAutocorrection(true).privacySensitive()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityLabel(tr("editTunnelViewTitle"))
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            HStack {
                Button(tr("actionCancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("actionSave"), action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
            }
        }.padding()
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
        .onAppear { if name.isEmpty { nameFocused = true } }
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        do {
            let config = try TunnelConfiguration(fromWgQuickConfig: configuration, called: name.trimmingCharacters(in: .whitespacesAndNewlines))
            saving = true
            if let tunnel {
                guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == original else {
                    saving = false
                    errorMessage = NEVPNError(.configurationStale).localizedUIString
                    return
                }
                manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: tunnel.onDemandOption) { error in
                    saving = false
                    if let error { errorMessage = error.alertText.message } else { saved(tunnel) }
                }
            } else {
                manager.add(tunnelConfiguration: config) { result in
                    saving = false
                    switch result {
                    case .success(let tunnel): saved(tunnel)
                    case .failure(let error): errorMessage = error.alertText.message
                    }
                }
            }
        } catch {
            errorMessage = (error as? WireGuardAppError)?.alertText.message ?? tr("alertBadConfigImportTitle")
        }
    }
}
