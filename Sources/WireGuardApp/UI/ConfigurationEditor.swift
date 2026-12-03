// SPDX-License-Identifier: MIT
import NetworkExtension
import SwiftUI

struct ConfigurationEditor: View {
    let manager: TunnelsManager
    let tunnel: TunnelContainer?
    let initial: TunnelConfiguration
    let onCancel: (() -> Void)?
    let saved: (TunnelContainer) -> Void
    @ObservedObject var draft: ConfigurationEditorDraft
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @FocusState private var focusedNumber: String?
    @AccessibilityFocusState private var validationFocused: Bool
    @State private var errorMessage: String?
    @State private var busy = false
    @State private var advanced = false
    @State private var onDemandExpanded = false
    @State private var routingExpanded = false
    @State private var expandedPeer: ObjectIdentifier?
    @State private var sourceDraft: SourceDraft?
    @State private var confirmation: Confirmation?
    @State private var importing = false
    @State private var archiveChoices: ConfigurationArchiveChoices?
    @State private var selectedArchiveProfile: (configuration: TunnelConfiguration, skipped: Int)?
    @State private var importNotice: String?
    @State private var exporting = false
    @State private var exportFile: ProfileConfigurationFile?

    private struct SourceDraft: Identifiable {
        let id = UUID()
        let text: String
    }

    private enum Confirmation: Identifiable {
        case replace(TunnelConfiguration, skipped: Int), regenerate
        var id: String {
            switch self { case .replace: return "replace"; case .regenerate: return "key" }
        }
    }

    init(manager: TunnelsManager, tunnel: TunnelContainer?, initial: TunnelConfiguration, draft: ConfigurationEditorDraft, onCancel: (() -> Void)? = nil, saved: @escaping (TunnelContainer) -> Void) {
        self.manager = manager
        self.tunnel = tunnel
        self.initial = initial
        self.onCancel = onCancel
        self.saved = saved
        self.draft = draft
    }

    private var creating: Bool { tunnel == nil }
    private var title: String {
        if !creating, let name = initial.name { return tr(format: "editorTitleForProfile", name) }
        return tr("newTunnelViewTitle")
    }
    private var named: Bool { !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        presentation
            .interactiveDismissDisabled(busy)
            .fileImporter(isPresented: $importing, allowedContentTypes: TunnelArchiveFormat.importTypes, onCompletion: importFile)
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
            .sheet(item: $archiveChoices, onDismiss: {
                guard let selected = selectedArchiveProfile else { return }
                selectedArchiveProfile = nil
                importProfile(selected.configuration, skipped: selected.skipped)
            }) { choices in
                archivePicker(choices)
            }
            .alert(item: $confirmation, content: alert)
    }

    private var presentation: some View {
        EditorSheet(title: title, cancel: cancelButton, confirm: saveButton, embedded: onCancel != nil) { editor }
            #if os(macOS)
            .frame(minWidth: 390, idealWidth: 575, minHeight: 390, idealHeight: 640)
            #endif
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                interfaceSection
                peerSection
                editorCard {
                    EditorDisclosureButton(title: tr("tunnelSectionTitleOnDemand"), summary: ActivateOnDemandViewModel(option: draft.onDemand.option).localizedInterfaceDescription,
                                           identifier: "editor-on-demand", expanded: $onDemandExpanded)
                    if onDemandExpanded { ProfileOnDemandFields(draft: $draft.onDemand) }
                    Divider()
                    EditorDisclosureButton(title: tr("macSettingsRouting"), identifier: "editor-routing", expanded: $routingExpanded)
                    if routingExpanded { ProfileRoutingFields(draft: draft) }
                }
            }
            .id(ObjectIdentifier(draft.model))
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
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focusedNumber != nil && UIDevice.current.userInterfaceIdiom != .pad {
                    Spacer()
                    Button(tr("editorKeyboardDone")) { focusedNumber = nil }
                        .accessibilityIdentifier("editor-keyboard-done")
                }
            }
        }
        #endif
    }

    private var cancelButton: some View {
        Button {
            if let onCancel { onCancel() } else { dismiss() }
        } label: { EditorActionLabel(title: tr("actionCancel")) }.keyboardShortcut(.cancelAction)
            .disabled(busy).accessibilityIdentifier("editor-cancel")
    }

    private var saveButton: some View {
        Button(action: save) { EditorActionLabel(title: tr("actionSave")) }.keyboardShortcut("s", modifiers: .command)
            .disabled(!named || busy || draft.onDemand.needsNetwork).accessibilityIdentifier("editor-save")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            if #available(iOS 16, macOS 13, *) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { transferActions }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { transferActions }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) { transferActions }
            }
            if let importNotice {
                Text(importNotice).font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor-import-notice")
            }
        }
    }

    @ViewBuilder private var transferActions: some View {
        Button(action: fileAction) {
            Label(tr(creating ? "editorImportFile" : "editorExportFile"),
                  systemImage: creating ? "square.and.arrow.down" : "square.and.arrow.up")
        }
        .foregroundStyle(.primary).modifier(EditorTransferStyle()).accessibilityIdentifier(creating ? "editor-import" : "editor-export")
        Button(action: editSource) {
            Label(tr("editorEditSource"), systemImage: "chevron.left.forwardslash.chevron.right")
        }
        .foregroundStyle(.primary).modifier(EditorTransferStyle()).accessibilityIdentifier("editor-source")
    }

    private var interfaceSection: some View {
        section(tr("tunnelSectionTitleInterface")) {
            field(tr("editorProfileName"), $draft.name, id: "configuration-name", focusName: true)
            ConfigurationListField(TunnelViewModel.InterfaceField.addresses.localizedUIString, value: draft.field(.addresses),
                                   placeholder: tr("editorAddressPlaceholder"), identifier: "configuration-addresses",
                                   structureEdited: draft.markListStructureEdited)
            ConfigurationListField(tr("browserDNSServers"), value: draft.dnsList(servers: true),
                                   placeholder: tr("editorDNSAddressPlaceholder"), identifier: "configuration-dns", structureEdited: draft.markListStructureEdited)
            ConfigurationListField(tr("browserDNSSearch"), value: draft.dnsList(servers: false),
                                   placeholder: "example.org", identifier: "configuration-search-domains", structureEdited: draft.markListStructureEdited)
            ConfigurationListField(TunnelViewModel.InterfaceField.dnsMatchDomains.localizedUIString, value: draft.field(.dnsMatchDomains),
                                   placeholder: "internal.example", identifier: "configuration-match-domains",
                                   guidance: tr("editorMatchDomainGuidance"), structureEdited: draft.markListStructureEdited)
            EditorDisclosureButton(title: tr("editorAdvanced"), identifier: "editor-advanced", expanded: $advanced)
            if advanced {
                VStack(alignment: .leading, spacing: EditorSpacing.fields) {
                    field(TunnelViewModel.InterfaceField.listenPort.localizedUIString, draft.field(.listenPort), id: "configuration-port", input: .number)
                    field(TunnelViewModel.InterfaceField.mtu.localizedUIString, draft.field(.mtu), id: "configuration-mtu", input: .number)
                    field(TunnelViewModel.InterfaceField.privateKey.localizedUIString, draft.field(.privateKey), id: "configuration-key", secret: true)
                    if !draft.model.interfaceData[.publicKey].isEmpty {
                        VStack(alignment: .leading, spacing: EditorSpacing.label) {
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
        editorCard {
            ListAdditionHeading(title: tr("browserPeers"), label: tr("addPeerButtonTitle"), identifier: "editor-add-peer") {
                expandedPeer = draft.addPeer().selfID
            }.font(.headline)
            ForEach(Array(draft.peerRows.enumerated()), id: \.element.selfID) { index, peer in
                Divider()
                peerFields(peer, index: index)
            }
        }
    }

    private func peerFields(_ peer: TunnelViewModel.PeerData, index: Int) -> some View {
        let title = peer[.endpoint].isEmpty ? tr(format: "editorPeerNumber", index + 1) : peer[.endpoint]
        let expanded = Binding(get: { expandedPeer == peer.selfID }, set: { expandedPeer = $0 ? peer.selfID : nil })
        return VStack(alignment: .leading, spacing: EditorSpacing.fields) {
            HStack(spacing: 8) {
                EditorDisclosureButton(title: title, identifier: "editor-peer-disclosure-" + String(index), expanded: expanded)
                ListEntryRemovalButton(value: draft.isBlankPeer(peer) ? "" : title,
                                       label: tr("deletePeerButtonTitle"), identifier: "editor-remove-peer") {
                    if expandedPeer == peer.selfID { expandedPeer = nil }
                    draft.remove(peer)
                }
            }
            if expanded.wrappedValue {
                field(TunnelViewModel.PeerField.publicKey.localizedUIString, draft.field(.publicKey, of: peer), id: "peer-publicKey")
                field(TunnelViewModel.PeerField.endpoint.localizedUIString, draft.field(.endpoint, of: peer), id: "peer-endpoint",
                      input: .network, placeholder: "IP:port", guidance: tr("editorEndpointGuidance"))
                ConfigurationListField(TunnelViewModel.PeerField.allowedIPs.localizedUIString, value: draft.field(.allowedIPs, of: peer),
                                       placeholder: tr("editorAddressPlaceholder"), identifier: "peer-allowedIPs",
                                       guidance: tr("editorAllowedIPsGuidance"), structureEdited: draft.markListStructureEdited)
                field(tr("editorKeepaliveSeconds"), draft.field(.persistentKeepAlive, of: peer), id: "peer-persistentKeepAlive",
                      input: .number, placeholder: tr("editorSecondsPlaceholder"))
                field(TunnelViewModel.PeerField.preSharedKey.localizedUIString, draft.field(.preSharedKey, of: peer), id: "peer-preSharedKey", secret: true)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder fields: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            editorCard(fields)
        }
    }

    private func editorCard<Content: View>(@ViewBuilder _ fields: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: EditorSpacing.fields, content: fields)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    private func field(_ label: String, _ text: Binding<String>, id: String, secret: Bool = false, focusName: Bool = false,
                       input: EditorInput.Kind = .text, placeholder: String? = nil, guidance: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: EditorSpacing.label) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
            if secret {
                SecureField(label, text: text).privacySensitive()
                    .modifier(EditorInput(label: label, id: id))
            } else if focusName {
                TextField(label, text: text).focused($nameFocused)
                    .modifier(EditorInput(label: label, id: id))
            } else if input == .number {
                let number = TextField(placeholder ?? label, text: text).focused($focusedNumber, equals: id)
                    .modifier(EditorInput(label: label, id: id, kind: input))
                #if os(iOS)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    HStack {
                        number.submitLabel(.done).onSubmit { focusedNumber = nil }
                        // Keep the action inside the sheet's touchable bounds.
                        if focusedNumber == id {
                            Button(tr("editorKeyboardDone")) { focusedNumber = nil }
                                .buttonStyle(.bordered).fixedSize()
                                .accessibilityIdentifier("editor-keyboard-done")
                        }
                    }
                } else { number }
                #else
                number
                #endif
            } else {
                TextField(placeholder ?? label, text: text)
                    .modifier(EditorInput(label: label, id: id, kind: input))
            }
            if let guidance { Text(verbatim: guidance).font(.footnote).foregroundStyle(.primary) }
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
        if TunnelArchiveFormat.matching(url) != nil {
            TunnelArchiveImporter.importConfigFiles(from: url) { result in
                busy = false
                switch result {
                case .failure(let error):
                    let text = error.alertText
                    errorMessage = text.message.isEmpty ? text.title : text.message
                case .success(let members):
                    let choices = ConfigurationArchiveChoices(members)
                    guard let first = choices.profiles.first else { errorMessage = tr("editorArchiveNoValidProfiles"); return }
                    if choices.profiles.count == 1 { importProfile(first, skipped: choices.skipped) }
                    else { archiveChoices = choices }
                }
            }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let imported = try? ProfileConfigurationFile.read(from: url)
                DispatchQueue.main.async {
                    busy = false
                    guard let imported else { errorMessage = tr("editorImportFailed"); return }
                    importProfile(imported, skipped: 0)
                }
            }
        }
    }

    private func archivePicker(_ choices: ConfigurationArchiveChoices) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("editorArchiveChoose")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let notice = ConfigurationArchiveChoices.notice(skipped: choices.skipped) {
                Text(notice).font(.callout).accessibilityIdentifier("archive-skipped")
            }
            List {
                ForEach(Array(choices.profiles.enumerated()), id: \.offset) { index, profile in
                    Button {
                        selectedArchiveProfile = (profile, choices.skipped)
                        archiveChoices = nil
                    } label: {
                        Label(profile.name ?? "", systemImage: "doc.text")
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("archive-profile-" + String(index))
                }
            }
            HStack {
                Spacer()
                Button(tr("actionCancel")) { archiveChoices = nil }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("archive-picker-cancel")
            }
        }
        .padding(20)
        #if os(macOS)
        .onExitCommand { archiveChoices = nil }
        .frame(minWidth: 330, idealWidth: 430, minHeight: 260, idealHeight: 360)
        #endif
    }

    private func importProfile(_ config: TunnelConfiguration, skipped: Int) {
        if draft.fieldsEdited || draft.name != (initial.name ?? "") { confirmation = .replace(config, skipped: skipped) }
        else { adopt(config, skipped: skipped) }
    }

    private func adopt(_ config: TunnelConfiguration, skipped: Int) {
        draft.replace(with: config)
        expandedPeer = nil
        errorMessage = nil
        importNotice = ConfigurationArchiveChoices.notice(skipped: skipped)
    }

    private func alert(_ choice: Confirmation) -> Alert {
        let cancel = Alert.Button.cancel(Text(tr("actionCancel")))
        switch choice {
        case .replace(let config, let skipped):
            let details = [tr("editorReplaceDetail"), ConfigurationArchiveChoices.notice(skipped: skipped)].compactMap { $0 }.joined(separator: " ")
            return Alert(title: Text(tr("editorReplaceDraft")), message: Text(details),
                         primaryButton: .destructive(Text(tr("editorReplaceButton"))) { adopt(config, skipped: skipped) }, secondaryButton: cancel)
        case .regenerate:
            return Alert(title: Text(tr("editorReplaceKey")), primaryButton: .destructive(Text(tr("tunnelInterfaceGenerateKeypair"))) {
                guard let key = PrivateKey.generate() else { errorMessage = tr("keyGenerationFailed"); return }
                draft.field(.privateKey).wrappedValue = key.base64Key
            }, secondaryButton: cancel)
        }
    }

    private func save() {
        guard !busy, named, !draft.onDemand.needsNetwork, let config = validated() else { return }
        busy = true
        if let tunnel {
            guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == initial, tunnel.onDemandOption == draft.originalOnDemand else {
                busy = false
                errorMessage = NEVPNError(.configurationStale).localizedDescription
                return
            }
            manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: draft.onDemand.option) { error in
                busy = false
                if let error { show(error) } else { saved(tunnel) }
            }
        } else {
            manager.add(tunnelConfiguration: config, onDemandOption: draft.onDemand.option) { result in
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

private enum EditorSpacing {
    static let label: CGFloat = 6
    static let fields: CGFloat = 14
}

private struct EditorInput: ViewModifier {
    enum Kind {
        case text, number, network
        #if os(iOS)
        var keyboard: UIKeyboardType {
            switch self {
            case .text: return .default
            case .number: return .numberPad
            case .network: return .URL
            }
        }
        #endif
    }

    let label: String
    let id: String
    var kind = Kind.text

    func body(content: Content) -> some View {
        content.textFieldStyle(.roundedBorder).disableAutocorrection(true)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(kind.keyboard)
            #endif
            .accessibilityLabel(label).accessibilityIdentifier(id)
    }
}

private struct EditorTransferStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, iOS 26, *) { content.buttonStyle(.glass) }
        else { content.buttonStyle(.bordered) }
    }
}

struct ConfigurationListField: View {
    let title: String
    @Binding var value: String
    let placeholder: String
    let identifier: String
    let guidance: String?
    let structureEdited: () -> Void
    @State private var rows: ConfigurationListRows
    @FocusState private var focused: UUID?

    init(_ title: String, value: Binding<String>, placeholder: String, identifier: String, guidance: String? = nil,
         structureEdited: @escaping () -> Void = {}) {
        self.title = title
        _value = value
        self.placeholder = placeholder
        self.identifier = identifier
        self.guidance = guidance
        self.structureEdited = structureEdited
        _rows = State(initialValue: ConfigurationListRows(value.wrappedValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EditorSpacing.label) {
            ListAdditionHeading(title: title, label: tr(format: "editorAddListEntry", title),
                                identifier: identifier + "-add", add: appendRow)
                .font(.subheadline)
            ForEach(Array(rows.entries.enumerated()), id: \.element.id) { index, entry in
                HStack(spacing: 8) {
                    TextField(placeholder, text: Binding(get: {
                        rows.entries.first(where: { $0.id == entry.id })?.text ?? ""
                    }, set: { text in
                        if let last = rows.edit(entry.id, text: text) { focused = last }
                        if value != rows.value { value = rows.value }
                    }))
                    .textFieldStyle(.roundedBorder).disableAutocorrection(true)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    #endif
                    .onSubmit {
                        if let next = rows.entries.dropFirst(index + 1).first {
                            focused = next.id
                        } else if !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            appendRow()
                        } else { focused = nil }
                    }
                    .focused($focused, equals: entry.id)
                    .accessibilityLabel(tr(format: "editorListEntry", title, index + 1))
                    .accessibilityIdentifier(identifier)
                    ListEntryRemovalButton(value: entry.text,
                        label: tr(format: "editorRemoveListEntry", title, index + 1), identifier: identifier + "-remove") {
                        structureEdited()
                        rows.remove(entry.id)
                        if value != rows.value { value = rows.value }
                        if focused == entry.id { focused = rows.entries.dropFirst(index).first?.id ?? rows.entries.last?.id }
                    }
                }
            }
            if let guidance { Text(verbatim: guidance).font(.footnote).foregroundStyle(.primary) }
        }
        .onChange(of: value) { rows.synchronize($0) }
    }

    private func appendRow() {
        let count = rows.entries.count
        focused = rows.append()
        if rows.entries.count != count { structureEdited() }
    }
}

private struct EditorDisclosureButton: View {
    let title: String
    var summary: String?
    let identifier: String
    @Binding var expanded: Bool

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                    .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 12)
                Text(verbatim: title).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if let summary { Text(verbatim: summary).font(.subheadline).foregroundStyle(.secondary) }
            }
            #if os(iOS)
            .frame(minHeight: 44)
            #else
            .frame(minHeight: 24)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue([summary, tr(expanded ? "editorDisclosureExpanded" : "editorDisclosureCollapsed")].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier(identifier)
    }
}

struct ListAdditionHeading: View {
    let title: String
    let label: String
    let identifier: String
    let add: () -> Void

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier + "-heading")
            Spacer(minLength: 6)
            Button(action: add) { ListControlIcon(symbol: "plus.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        }
    }
}

private struct ListControlIcon: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.body)
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            #else
            .frame(minWidth: 22, minHeight: 22)
            #endif
            .contentShape(Rectangle())
    }
}

struct ListEntryRemovalButton: View {
    let value: String
    let label: String
    let identifier: String
    let remove: () -> Void
    @State private var confirming = false

    private var icon: some View { ListControlIcon(symbol: "minus.circle") }

    var body: some View {
        if value.isEmpty {
            icon.hidden().accessibilityHidden(true).allowsHitTesting(false)
        } else {
            Button { confirming = true } label: { icon }
                .buttonStyle(.borderless)
                .accessibilityLabel(label)
                .accessibilityValue(Text(verbatim: value))
                .accessibilityIdentifier(identifier)
                .confirmationDialog(Text(verbatim: label), isPresented: $confirming, titleVisibility: .visible) {
                    Button(tr("tunnelsListDeleteButtonTitle"), role: .destructive, action: remove)
                        .accessibilityIdentifier(identifier + "-confirm")
                    Button(tr("actionCancel"), role: .cancel) {}
                } message: {
                    Text(verbatim: value)
                }
        }
    }
}

private struct EditorActionLabel: View {
    let title: String

    var body: some View {
        Text(verbatim: title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            #if os(macOS)
            .padding(.horizontal, 4)
            #endif
    }
}

#if os(iOS)
private struct CompactEditorActionStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .body) private var touchSize: CGFloat = 44

    // Keep white confirmation text legible on the tinted capsule, including the
    // bright portions of Liquid Glass. UIKit supplies the high-contrast blue.
    private var confirmationTint: Color {
        let traits = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .light), UITraitCollection(accessibilityContrast: .high)])
        return Color(UIColor.systemBlue.resolvedColor(with: traits))
    }

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.font(.body.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 6)
        Group {
            if #available(iOS 26, *) {
                if prominent {
                    label.foregroundStyle(.white).glassEffect(.regular.tint(confirmationTint).interactive(), in: .capsule)
                } else {
                    label.foregroundStyle(.primary).glassEffect(.regular.interactive(), in: .capsule)
                }
            } else {
                label.foregroundStyle(prominent ? Color.white : Color.primary)
                    .background(prominent ? confirmationTint : Color.secondary.opacity(0.13), in: Capsule())
            }
        }
        .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
        .frame(minWidth: max(44, touchSize), minHeight: max(44, touchSize))
        .contentShape(Rectangle())
    }
}
#endif

private struct EditorSheet<Content: View, Cancel: View, Confirm: View>: View {
    let title: String
    let cancel: Cancel
    let confirm: Confirm
    var embedded = false
    @ViewBuilder let content: () -> Content

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var headerTypeSize
    #endif

    var body: some View {
        #if os(iOS)
        if widthClass == .regular {
            if embedded {
                regularEditor
            } else if #available(iOS 16, *) {
                NavigationStack { regularEditor }
            } else {
                NavigationView { regularEditor }.navigationViewStyle(.stack)
            }
        } else { compactEditor }
        #else
        desktopEditor
        #endif
    }

    #if os(iOS)
    private var regularEditor: some View {
        content().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { cancel.controlSize(.regular).padding(.leading, 4) }
                ToolbarItem(placement: .confirmationAction) { confirm.controlSize(.regular).padding(.trailing, 4) }
            }
    }

    private var compactEditor: some View {
        VStack(spacing: 0) {
            Group {
                if headerTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
                        HStack {
                            cancel.buttonStyle(CompactEditorActionStyle(prominent: false))
                            Spacer()
                            confirm.buttonStyle(CompactEditorActionStyle(prominent: true))
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        cancel.buttonStyle(CompactEditorActionStyle(prominent: false))
                        Text(verbatim: title).font(.headline).multilineTextAlignment(.center)
                            .lineLimit(2).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                        confirm.buttonStyle(CompactEditorActionStyle(prominent: true))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.bar)
            Divider()
            content()
        }
    }
    #else
    private var desktopEditor: some View {
        content().safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                cancel
                confirm.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 18).padding(.vertical, 10).background(.bar)
        }
    }
    #endif
}

private struct ConfigurationSourceEditor: View {
    let name: String
    @State var source: String
    let apply: (TunnelConfiguration) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        EditorSheet(title: tr("editorConfigurationSource"), cancel: cancelButton, confirm: applyButton) {
            VStack(alignment: .leading, spacing: 12) {
                Label(tr("editorPrivateKeyHint"), systemImage: "lock.fill").font(.subheadline).foregroundStyle(.secondary)
                SourceTextEditor(text: $source).privacySensitive()
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).accessibilityIdentifier("configuration-source-error")
                }
            }.padding(16)
        }
        #if os(macOS)
        .frame(minWidth: 355, idealWidth: 530, minHeight: 300, idealHeight: 440)
        #endif
    }

    private var cancelButton: some View {
        Button { dismiss() } label: { EditorActionLabel(title: tr("actionCancel")) }.keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("editor-source-cancel")
    }

    private var applyButton: some View {
        Button {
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
        } label: { EditorActionLabel(title: tr("editorApply")) }
        .keyboardShortcut("s", modifiers: .command).accessibilityIdentifier("editor-source-apply")
    }
}
