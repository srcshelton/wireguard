// SPDX-License-Identifier: MIT
import NetworkExtension
import SwiftUI

struct ConfigurationEditor: View {
    let manager: TunnelsManager
    let tunnel: TunnelContainer?
    let original: TunnelConfiguration?
    @State var name: String
    @State var configuration: String
    let saved: (TunnelContainer) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @AccessibilityFocusState private var validationFocused: Bool
    @State private var errorMessage: String?
    @State private var saving = false

    private enum Field { case name, source }
    private var title: String { tr(tunnel == nil ? "newTunnelViewTitle" : "editTunnelViewTitle") }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        presentation
            .onAppear { if name.isEmpty { focus = .name } }
            .interactiveDismissDisabled(saving)
    }

    private var presentation: AnyView {
        #if os(iOS)
        if #available(iOS 16, *) {
            return AnyView(NavigationStack { editor })
        }
        return AnyView(NavigationView { editor }.navigationViewStyle(.stack))
        #else
        return AnyView(editor.frame(minWidth: 360, idealWidth: 560, minHeight: 280, idealHeight: 460))
        #endif
    }

    private var editor: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    #if os(macOS)
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    #endif

                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("editorProfileName")).font(.headline)
                            .accessibilityHidden(true)
                        TextField("", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(tr("editorProfileName"))
                            .accessibilityIdentifier("configuration-name")
                            .focused($focus, equals: .name)
                            .onSubmit { focus = .source }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label(tr("editorConfigurationSource"), systemImage: "lock")
                            .font(.headline)
                            .accessibilityHidden(true)
                        TextEditor(text: $configuration)
                            .font(.body.monospaced())
                            .disableAutocorrection(true)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .privacySensitive()
                            .focused($focus, equals: .source)
                            .accessibilityLabel(tr("editorConfigurationSource"))
                            .accessibilityHint(tr("editorPrivateKeyHint"))
                            .accessibilityIdentifier("configuration-source")
                            .padding(6)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.3)))
                            .frame(minHeight: max(140, geometry.size.height * 0.55))
                        Text(tr("editorPrivateKeyHint"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }

                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .disabled(saving)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.regularMaterial)
                    .accessibilityFocused($validationFocused)
                    .accessibilityIdentifier("configuration-error")
                    .onAppear { validationFocused = true }
            }
        }
        #if os(iOS)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("actionCancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("actionSave"), action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(trimmedName.isEmpty || saving)
            }
        }
    }

    private func save() {
        guard !saving, !trimmedName.isEmpty else { return }
        do {
            let config = try TunnelConfiguration(fromWgQuickConfig: configuration, called: trimmedName)
            errorMessage = nil
            saving = true
            if let tunnel {
                guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == original else {
                    saving = false
                    errorMessage = NEVPNError(.configurationStale).localizedUIString
                    return
                }
                manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: tunnel.onDemandOption) { error in
                    saving = false
                    if let error { show(error) } else { saved(tunnel) }
                }
            } else {
                manager.add(tunnelConfiguration: config) { result in
                    saving = false
                    switch result {
                    case .success(let tunnel): saved(tunnel)
                    case .failure(let error): show(error)
                    }
                }
            }
        } catch let error as TunnelConfiguration.ParseError {
            // Raw invalid lines can contain a private or preshared key.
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
            focus = .source
        } catch {
            errorMessage = tr("alertSystemErrorMessageTunnelConfigurationInvalid")
        }
    }

    private func show(_ error: TunnelsManagerError) {
        let text = error.alertText
        errorMessage = text.message.isEmpty ? text.title : text.message
        switch error {
        case .tunnelNameEmpty, .tunnelAlreadyExistsWithThatName: focus = .name
        default: break
        }
    }
}
