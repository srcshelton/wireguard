// SPDX-License-Identifier: MIT
import NetworkExtension
import SwiftUI

struct ConfigurationEditor: View {
    let manager: TunnelsManager
    let tunnel: TunnelContainer?
    let initial: TunnelConfiguration
    let saved: (TunnelContainer) -> Void
    @StateObject private var draft: ConfigurationEditorDraft
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @AccessibilityFocusState private var validationFocused: Bool
    @State private var errorMessage: String?
    @State private var busy = false
    @State private var advanced = false
    @State private var expandedPeer: ObjectIdentifier?
    @State private var sourceDraft: SourceDraft?
    @State private var confirmation: Confirmation?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportFile: ProfileConfigurationFile?

    private struct SourceDraft: Identifiable {
        let id = UUID()
        let text: String
    }

    private enum Confirmation: Identifiable {
        case replace(TunnelConfiguration), regenerate, remove(TunnelViewModel.PeerData)
        var id: String {
            switch self { case .replace: return "replace"; case .regenerate: return "key"; case .remove: return "peer" }
        }
    }

    init(manager: TunnelsManager, tunnel: TunnelContainer?, initial: TunnelConfiguration, saved: @escaping (TunnelContainer) -> Void) {
        self.manager = manager
        self.tunnel = tunnel
        self.initial = initial
        self.saved = saved
        _draft = StateObject(wrappedValue: ConfigurationEditorDraft(initial))
    }

    private var creating: Bool { tunnel == nil }
    private var title: String { tr(creating ? "newTunnelViewTitle" : "editTunnelViewTitle") }
    private var named: Bool { !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        presentation
            .interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $importing, allowedContentTypes: [ProfileConfigurationFile.contentType], onCompletion: importFile)
            .fileExporter(isPresented: $exporting, document: exportFile, contentType: ProfileConfigurationFile.contentType,
                          defaultFilename: ProfileConfigurationFile.suggestedName(for: draft.name)) { result in
                exportFile = nil
                if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                    errorMessage = tr("editorExportFailed")
                }
            }
            .sheet(item: $sourceDraft) { source in
                ConfigurationSourceEditor(name: draft.name, source: source.text) { config in
                    draft.replace(with: config)
                    expandedPeer = nil
                    errorMessage = nil
                    sourceDraft = nil
                }
            }
            .alert(item: $confirmation, content: alert)
    }

    private var presentation: AnyView {
        #if os(iOS)
        if #available(iOS 16, *) { return AnyView(NavigationStack { editor }) }
        return AnyView(NavigationView { editor }.navigationViewStyle(.stack))
        #else
        return AnyView(editor.frame(minWidth: 390, idealWidth: 575, minHeight: 390, idealHeight: 640))
        #endif
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                interfaceSection
                peerSection
                Button(action: editSource) {
                    Label(tr("editorEditSource"), systemImage: "chevron.left.forwardslash.chevron.right")
                }.accessibilityIdentifier("editor-source")
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(20).frame(maxWidth: .infinity)
        }
        .disabled(busy)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar).accessibilityIdentifier("configuration-error").accessibilityFocused($validationFocused)
                    .onAppear { validationFocused = true }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("actionCancel")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("actionSave"), action: save).keyboardShortcut("s", modifiers: .command).disabled(!named || busy)
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: creating ? "plus.square" : "slider.horizontal.3")
                    .font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            Button(action: fileAction) {
                Label(tr(creating ? "editorImportFile" : "editorExportFile"),
                      systemImage: creating ? "square.and.arrow.down" : "square.and.arrow.up")
            }
            .modifier(EditorTransferStyle())
            .accessibilityIdentifier(creating ? "editor-import" : "editor-export")
        }
    }

    private var interfaceSection: some View {
        section(tr("tunnelSectionTitleInterface")) {
            field(tr("editorProfileName"), $draft.name, id: "configuration-name", focusName: true)
            field(TunnelViewModel.InterfaceField.addresses.localizedUIString, draft.field(.addresses), id: "configuration-addresses")
            field(TunnelViewModel.InterfaceField.dns.localizedUIString, draft.field(.dns), id: "configuration-dns")
            field(TunnelViewModel.InterfaceField.dnsMatchDomains.localizedUIString, draft.field(.dnsMatchDomains), id: "configuration-match-domains")
            DisclosureGroup(tr("editorAdvanced"), isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 10) {
                    field(TunnelViewModel.InterfaceField.listenPort.localizedUIString, draft.field(.listenPort), id: "configuration-port")
                    field(TunnelViewModel.InterfaceField.mtu.localizedUIString, draft.field(.mtu), id: "configuration-mtu")
                    field(TunnelViewModel.InterfaceField.privateKey.localizedUIString, draft.field(.privateKey), id: "configuration-key", secret: true)
                    if !draft.model.interfaceData[.publicKey].isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(TunnelViewModel.InterfaceField.publicKey.localizedUIString).font(.subheadline).foregroundStyle(.secondary)
                            Text(draft.model.interfaceData[.publicKey]).font(.body.monospaced()).textSelection(.enabled)
                        }
                    }
                    Button(tr("tunnelInterfaceGenerateKeypair")) { confirmation = .regenerate }
                }.padding(.top, 8)
            }
        }
    }

    private var peerSection: some View {
        section(tr("browserPeers")) {
            ForEach(draft.model.peersData, id: \.selfID) { peer in
                peerFields(peer)
                Divider()
            }
            Button { expandedPeer = draft.addPeer().selfID } label: {
                Label(tr("addPeerButtonTitle"), systemImage: "plus")
            }.accessibilityIdentifier("editor-add-peer")
        }
    }

    private func peerFields(_ peer: TunnelViewModel.PeerData) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { expandedPeer == peer.selfID }, set: { expandedPeer = $0 ? peer.selfID : nil })) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach([TunnelViewModel.PeerField.publicKey, .endpoint, .allowedIPs, .persistentKeepAlive, .preSharedKey], id: \.self) { key in
                    field(key.localizedUIString, draft.field(key, of: peer), id: "peer-" + String(describing: key), secret: key == .preSharedKey)
                }
                Button(tr("deletePeerButtonTitle"), role: .destructive) { confirmation = .remove(peer) }
            }.padding(.vertical, 6)
        } label: {
            Text(peer[.endpoint].isEmpty ? tr(format: "editorPeerNumber", peer.index + 1) : peer[.endpoint])
                .lineLimit(2)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder fields: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12, content: fields)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func field(_ label: String, _ text: Binding<String>, id: String, secret: Bool = false, focusName: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
            Group {
                if secret { SecureField("", text: text).privacySensitive() }
                else if focusName { TextField("", text: text).focused($nameFocused) }
                else { TextField("", text: text) }
            }
            .textFieldStyle(.roundedBorder).disableAutocorrection(true)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .accessibilityLabel(label).accessibilityIdentifier(id)
        }
    }

    private func validated() -> TunnelConfiguration? {
        switch draft.validated() {
        case .saved(let config): errorMessage = nil; return config
        case .error(let message): errorMessage = message; return nil
        }
    }

    private func editSource() {
        guard let config = validated() else { return }
        sourceDraft = SourceDraft(text: config.asWgQuickConfig())
    }

    private func fileAction() {
        if creating { importing = true; return }
        guard let config = validated() else { return }
        let present = {
            guard let tunnel, manager.tunnels.contains(tunnel), tunnel.isTunnelAvailableToUser else {
                errorMessage = tr("configurationUnavailable")
                return
            }
            exportFile = ProfileConfigurationFile(config)
            exporting = true
        }
        if TunnelsManager.isPreview { present() }
        else {
            #if os(macOS)
            PrivateDataConfirmation.confirmAccess(to: tr("macExportPrivateData"), present)
            #else
            PrivateDataConfirmation.confirmAccess(to: tr("iosExportPrivateData"), present)
            #endif
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError { errorMessage = tr("editorImportFailed") }
            return
        }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let imported = try? ProfileConfigurationFile.read(from: url)
            DispatchQueue.main.async {
                busy = false
                guard let imported else { errorMessage = tr("editorImportFailed"); return }
                if draft.fieldsEdited || draft.name != (initial.name ?? "") { confirmation = .replace(imported) }
                else { adopt(imported) }
            }
        }
    }

    private func adopt(_ config: TunnelConfiguration) {
        draft.replace(with: config)
        expandedPeer = nil
        errorMessage = nil
    }

    private func alert(_ choice: Confirmation) -> Alert {
        let cancel = Alert.Button.cancel(Text(tr("actionCancel")))
        switch choice {
        case .replace(let config):
            return Alert(title: Text(tr("editorReplaceDraft")), message: Text(tr("editorReplaceDetail")),
                         primaryButton: .destructive(Text(tr("editorReplaceButton"))) { adopt(config) }, secondaryButton: cancel)
        case .regenerate:
            return Alert(title: Text(tr("editorReplaceKey")), primaryButton: .destructive(Text(tr("tunnelInterfaceGenerateKeypair"))) {
                guard let key = PrivateKey.generate() else { errorMessage = tr("keyGenerationFailed"); return }
                draft.field(.privateKey).wrappedValue = key.base64Key
            }, secondaryButton: cancel)
        case .remove(let peer):
            return Alert(title: Text(tr("deletePeerConfirmationAlertMessage")), primaryButton: .destructive(Text(tr("tunnelsListDeleteButtonTitle"))) {
                draft.remove(peer)
            }, secondaryButton: cancel)
        }
    }

    private func save() {
        guard !busy, named, let config = validated() else { return }
        busy = true
        if let tunnel {
            guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == initial else {
                busy = false
                errorMessage = NEVPNError(.configurationStale).localizedDescription
                return
            }
            manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: tunnel.onDemandOption) { error in
                busy = false
                if let error { show(error) } else { saved(tunnel) }
            }
        } else {
            manager.add(tunnelConfiguration: config) { result in
                busy = false
                switch result { case .success(let tunnel): saved(tunnel); case .failure(let error): show(error) }
            }
        }
    }

    private func show(_ error: TunnelsManagerError) {
        let text = error.alertText
        errorMessage = text.message.isEmpty ? text.title : text.message
        switch error { case .tunnelNameEmpty, .tunnelAlreadyExistsWithThatName: nameFocused = true; default: break }
    }
}

private extension TunnelViewModel.PeerData {
    var selfID: ObjectIdentifier { ObjectIdentifier(self) }
}

private struct EditorTransferStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, iOS 26, *) { content.buttonStyle(.glass) }
        else { content.buttonStyle(.bordered) }
    }
}

private struct ConfigurationSourceEditor: View {
    let name: String
    @State var source: String
    let apply: (TunnelConfiguration) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("editorConfigurationSource")).font(.title2.bold())
            Label(tr("editorPrivateKeyHint"), systemImage: "lock.fill").font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: $source).font(.body.monospaced()).privacySensitive().disableAutocorrection(true)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityLabel(tr("editorConfigurationSource")).accessibilityIdentifier("configuration-source")
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).accessibilityIdentifier("configuration-source-error") }
            HStack {
                Spacer()
                Button(tr("actionCancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("editorApply")) {
                    do {
                        try apply(TunnelConfiguration(fromWgQuickConfig: source, called: name))
                    } catch let error as TunnelConfiguration.ParseError {
                        // Invalid source lines can contain a private or preshared key.
                        switch error {
                        case .invalidLine, .peerHasInvalidTransferBytes, .peerHasInvalidLastHandshakeTime:
                            errorMessage = tr("editorInvalidLine")
                        case .multipleEntriesForKey:
                            errorMessage = tr("editorDuplicateSetting")
                        case .interfaceHasNoPrivateKey, .peerHasNoPublicKey:
                            errorMessage = error.alertText.title
                        default:
                            let text = error.alertText
                            errorMessage = text.message.isEmpty ? text.title : text.message
                        }
                    } catch {
                        errorMessage = tr("alertSystemErrorMessageTunnelConfigurationInvalid")
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20)
        #if os(macOS)
        .frame(minWidth: 355, idealWidth: 530, minHeight: 300, idealHeight: 440)
        #endif
    }
}
