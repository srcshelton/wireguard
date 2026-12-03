// SPDX-License-Identifier: MIT
import SwiftUI
#if os(iOS)
import NetworkExtension
#endif

struct ProfileOnDemandFields: View {
    @Binding var draft: ProfileOnDemandDraft
    @FocusState private var focusedNetwork: UUID?

    #if os(iOS)
    @State private var connectedNetwork: String?

    private func readConnectedNetwork() {
        #if targetEnvironment(simulator)
        connectedNetwork = "Simulator Wi-Fi"
        #elseif !WG_PREVIEW
        NEHotspotNetwork.fetchCurrent { network in
            DispatchQueue.main.async { connectedNetwork = network?.ssid }
        }
        #endif
    }
    #endif

    var body: some View {
        #if os(iOS)
        Toggle(tr("tunnelOnDemandCellular"), isOn: $draft.nonWiFi).accessibilityIdentifier("on-demand-cellular")
        #else
        Toggle(tr("tunnelOnDemandEthernet"), isOn: $draft.nonWiFi).accessibilityIdentifier("on-demand-ethernet")
        #endif
        Toggle(tr("tunnelOnDemandWiFi"), isOn: $draft.wifi).accessibilityIdentifier("on-demand-wifi")
        if draft.wifi {
            if draft.rule == .anySSID {
                Text(tr("macSettingsWiFiNetworks")).font(.subheadline)
            } else {
                ListAdditionHeading(title: tr("macSettingsWiFiNetworks"), label: tr("macSettingsAddNetwork"),
                                    identifier: "add-on-demand-network") { focusedNetwork = draft.addNetwork() }
                    .font(.subheadline)
            }
            #if os(iOS)
            Picker(tr("macSettingsWiFiNetworks"), selection: $draft.rule) {
                Text(tr("macSettingsWiFiAny")).tag(ActivateOnDemandViewModel.OnDemandSSIDOption.anySSID)
                Text(tr("macSettingsWiFiOnly")).tag(ActivateOnDemandViewModel.OnDemandSSIDOption.onlySpecificSSIDs)
                Text(tr("macSettingsWiFiExcept")).tag(ActivateOnDemandViewModel.OnDemandSSIDOption.exceptSpecificSSIDs)
            }.pickerStyle(.menu).accessibilityIdentifier("on-demand-network-rule")
                .onAppear { if draft.rule != .anySSID { readConnectedNetwork() } }
                .onChange(of: draft.rule) { if $0 != .anySSID { readConnectedNetwork() } }
            #else
            WiFiNetworkRulePicker(selection: $draft.rule).fixedSize(horizontal: true, vertical: true)
            #endif
            if draft.rule != .anySSID {
                ForEach(draft.networks) { network in
                    HStack(spacing: 8) {
                        TextField(tr("macSettingsNetworkName"), text: Binding(get: {
                            draft.networks.first { $0.id == network.id }?.name ?? ""
                        }, set: { draft.updateNetwork(network.id, to: $0) }))
                        .textFieldStyle(.roundedBorder).disableAutocorrection(true)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).submitLabel(.done)
                        .onSubmit { focusedNetwork = nil }
                        #endif
                        .focused($focusedNetwork, equals: network.id)
                        .accessibilityIdentifier("on-demand-network-name")
                        ListEntryRemovalButton(value: network.name, label: tr("macSettingsRemoveNetwork"),
                                               identifier: "remove-on-demand-network") {
                            guard let index = draft.networks.firstIndex(where: { $0.id == network.id }) else { return }
                            draft.networks.remove(at: index)
                            if focusedNetwork == network.id { focusedNetwork = draft.networks.dropFirst(index).first?.id ?? draft.networks.last?.id }
                        }
                    }
                }
                #if os(iOS)
                if let connectedNetwork, !connectedNetwork.isEmpty, !draft.networks.contains(where: { $0.name == connectedNetwork }) {
                    Button(tr(format: "tunnelOnDemandAddMessageAddConnectedSSID (%@)", connectedNetwork)) {
                        let row = draft.addNetwork()
                        draft.updateNetwork(row, to: connectedNetwork)
                    }.accessibilityIdentifier("on-demand-add-connected-network")
                }
                #endif
                if draft.needsNetwork {
                    Text(tr("macSettingsNeedsNetwork")).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ProfileRoutingFields: View {
    @ObservedObject var draft: ConfigurationEditorDraft

    var body: some View {
        Toggle(tr("tunnelPeerExcludePrivateIPs"), isOn: Binding(
            get: { draft.routingPeer?.excludePrivateIPsValue ?? false }, set: draft.setPrivateRangeExclusion))
            .disabled(draft.routingPeer == nil).accessibilityIdentifier("editor-exclude-private")
        Text(tr("editorRoutingExplanation"))
        Text(verbatim: TunnelViewModel.PeerData.excludedIPv4Ranges.joined(separator: ", "))
            .font(.callout.monospaced()).textSelection(.enabled).accessibilityIdentifier("editor-routing-ranges")
        Text(tr("editorRoutingDNS")).foregroundStyle(.secondary)
        if draft.routingPeer == nil {
            Text(tr("editorRoutingNeedsPeer")).foregroundStyle(.secondary)
        }
    }
}

#if os(macOS)
private struct WiFiNetworkRulePicker: NSViewRepresentable {
    typealias Rule = ActivateOnDemandViewModel.OnDemandSSIDOption

    @Binding var selection: Rule

    private static let options: [(rule: Rule, title: String)] = [
        (.anySSID, "macSettingsWiFiAny"), (.onlySpecificSSIDs, "macSettingsWiFiOnly"), (.exceptSpecificSSIDs, "macSettingsWiFiExcept")
    ]

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.addItems(withTitles: Self.options.map { tr($0.title) })
        button.setAccessibilityIdentifier("on-demand-network-rule")
        button.setAccessibilityLabel(tr("macSettingsWiFiNetworks"))
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectRule(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        if let index = Self.options.firstIndex(where: { $0.rule == selection }), button.indexOfSelectedItem != index {
            button.selectItem(at: index)
        }
    }

    final class Coordinator: NSObject {
        var selection: Binding<Rule>

        init(selection: Binding<Rule>) { self.selection = selection }

        @objc func selectRule(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard WiFiNetworkRulePicker.options.indices.contains(index) else { return }
            selection.wrappedValue = WiFiNetworkRulePicker.options[index].rule
        }
    }
}
#endif
