// SPDX-License-Identifier: MIT
import NetworkExtension
import SwiftUI

struct ConnectionOptions: View {
    @ObservedObject var manager: TunnelsManager
    @State var tunnel: TunnelContainer
    let selected: (TunnelContainer) -> Void

    var body: some View {
        ConnectionOptionsForm(manager: manager, tunnel: tunnel) { next in
            tunnel = next
            selected(next)
        }.id(ObjectIdentifier(tunnel))
    }
}

private struct NetworkName: Identifiable {
    let id = UUID()
    var name: String
}

private struct ConnectionOptionsForm: View {
    @ObservedObject var manager: TunnelsManager
    let tunnel: TunnelContainer
    let switchProfile: (TunnelContainer) -> Void
    // These snapshots must survive SwiftUI rebuilding the view while the sheet is open.
    @State private var original: TunnelConfiguration?
    @State private var originalOption: ActivateOnDemandOption
    @State private var routeState: (available: Bool, enabled: Bool)

    @Environment(\.dismiss) private var dismiss
    @State private var ethernet: Bool
    @State private var wifi: Bool
    @State private var ssidRule: ActivateOnDemandViewModel.OnDemandSSIDOption
    @State private var networks: [NetworkName]
    @FocusState private var focusedNetwork: UUID?
    @State private var switchTarget: TunnelContainer?
    @State private var excludePrivate: Bool
    @State private var saving = false
    @State private var error: String?

    init(manager: TunnelsManager, tunnel: TunnelContainer, switchProfile: @escaping (TunnelContainer) -> Void) {
        self.switchProfile = switchProfile
        self.manager = manager
        self.tunnel = tunnel
        _originalOption = State(initialValue: tunnel.onDemandOption)
        let config = tunnel.tunnelConfiguration
        _original = State(initialValue: config.map { TunnelConfiguration(name: $0.name, interface: $0.interface, peers: $0.peers) })
        let model = ActivateOnDemandViewModel(tunnel: tunnel)
        _ethernet = State(initialValue: model.isNonWiFiInterfaceEnabled)
        _wifi = State(initialValue: model.isWiFiInterfaceEnabled)
        _ssidRule = State(initialValue: model.ssidOption)
        let savedNetworks = model.selectedSSIDs.filter { !$0.isEmpty }
        _networks = State(initialValue: (savedNetworks.isEmpty ? [""] : savedNetworks).map { NetworkName(name: $0) })
        let allowed = Set(config?.peers.first?.allowedIPs.map(\.stringRepresentation) ?? [])
        let (available, enabled) = TunnelViewModel.PeerData.excludePrivateIPsFieldStates(isSinglePeer: config?.peers.count == 1, allowedIPs: allowed)
        _routeState = State(initialValue: (available, enabled))
        _excludePrivate = State(initialValue: enabled)
    }

    private var ssids: [String] { networks.map(\.name).filter { !$0.isEmpty } }
    private var needsSSID: Bool { wifi && ssidRule != .anySSID && ssids.isEmpty }

    private var option: ActivateOnDemandOption {
        let model = ActivateOnDemandViewModel()
        model.isNonWiFiInterfaceEnabled = ethernet
        model.isWiFiInterfaceEnabled = wifi
        model.ssidOption = ssidRule
        model.selectedSSIDs = ssids
        return model.toOnDemandOption()
    }

    private func chooseProfile(_ next: TunnelContainer) {
        guard next !== tunnel else { return }
        let originalModel = ActivateOnDemandViewModel(option: originalOption)
        if ethernet != originalModel.isNonWiFiInterfaceEnabled || wifi != originalModel.isWiFiInterfaceEnabled ||
            ssidRule != originalModel.ssidOption || ssids != originalModel.selectedSSIDs || excludePrivate != routeState.enabled {
            switchTarget = next
        } else {
            switchProfile(next)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("macSettingsOptions")).font(.title2.bold()).padding([.top, .horizontal], 20)
            SettingsForm {
                SettingsSection("macSettingsProfile") {
                    Picker(tr("macSettingsProfile"), selection: Binding(get: { tunnel }, set: chooseProfile)) {
                        ForEach(manager.tunnels.filter(\.isTunnelAvailableToUser), id: \.self) { Text($0.name).tag($0) }
                    }.accessibilityIdentifier("connection-profile")
                }
                SettingsSection(title: tr(format: "macSettingsOnDemandForProfile", tunnel.name)) {
                    Toggle(tr("tunnelOnDemandEthernet"), isOn: $ethernet).accessibilityIdentifier("on-demand-ethernet")
                    Toggle(tr("tunnelOnDemandWiFi"), isOn: $wifi).accessibilityIdentifier("on-demand-wifi")
                }
                if wifi {
                    SettingsSection("macSettingsWiFiNetworks") {
                        WiFiNetworkRulePicker(selection: $ssidRule)
                            .fixedSize(horizontal: true, vertical: true)
                        if ssidRule != .anySSID {
                            ForEach(networks) { network in
                                let id = network.id
                                HStack {
                                    TextField(tr("macSettingsNetworkName"), text: Binding(get: {
                                        networks.first(where: { $0.id == id })?.name ?? ""
                                    }, set: { name in
                                        guard let index = networks.firstIndex(where: { $0.id == id }) else { return }
                                        networks[index].name = name
                                        if name.isEmpty { networks.removeAll { $0.id != id && $0.name.isEmpty } }
                                    }))
                                        .accessibilityIdentifier("on-demand-network-name")
                                        .focused($focusedNetwork, equals: id)
                                    ListEntryRemovalButton(value: network.name, label: tr("macSettingsRemoveNetwork"),
                                                           identifier: "remove-on-demand-network") {
                                        guard let index = networks.firstIndex(where: { $0.id == id }) else { return }
                                        networks.remove(at: index)
                                        if focusedNetwork == id {
                                            focusedNetwork = networks.dropFirst(index).first?.id ?? networks.last?.id
                                        }
                                    }
                                }
                            }
                            Button {
                                if let blank = networks.first(where: { $0.name.isEmpty }) {
                                    focusedNetwork = blank.id
                                    return
                                }
                                let network = NetworkName(name: "")
                                networks.append(network)
                                focusedNetwork = network.id
                            } label: {
                                Label(tr("macSettingsAddNetwork"), systemImage: "plus")
                            }.accessibilityIdentifier("add-on-demand-network")
                            if needsSSID {
                                Text(tr("macSettingsNeedsNetwork")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if routeState.available {
                    SettingsSection("macSettingsRouting") {
                        Toggle(tr("tunnelPeerExcludePrivateIPs"), isOn: $excludePrivate)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red).padding(.horizontal, 20) }
            HStack {
                Spacer()
                Button(tr("actionCancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("actionSave"), action: save).keyboardShortcut(.defaultAction)
                    .disabled(needsSSID || original == nil || !manager.tunnels.contains(tunnel))
            }.padding(16).background(.bar)
        }
        .disabled(saving).interactiveDismissDisabled(saving)
        .frame(minWidth: 440, idealWidth: 490, minHeight: 465, idealHeight: 515)
        .alert(tr("macSettingsSwitchPrompt"), isPresented: Binding(get: { switchTarget != nil }, set: { if !$0 { switchTarget = nil } }), presenting: switchTarget) { next in
            Button(tr("actionCancel"), role: .cancel) {}
            Button(tr("macSettingsDiscardSwitch"), role: .destructive) { switchProfile(next) }
        } message: { next in Text(tr(format: "macSettingsSwitchDetail", tunnel.name, next.name)) }
        .onAppear { if original == nil { error = tr("configurationUnavailable") } }
    }

    private func save() {
        guard !saving, !needsSSID, let original else { return }
        guard tunnel.isTunnelAvailableToUser else { error = tr("configurationUnavailable"); return }
        guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == original, tunnel.onDemandOption == originalOption else {
            error = NEVPNError(.configurationStale).localizedUIString
            return
        }
        var config = original
        if routeState.available && excludePrivate != routeState.enabled {
            var peers = original.peers
            let updated = TunnelViewModel.PeerData.modifiedAllowedIPs(currentAllowedIPs: peers[0].allowedIPs.map(\.stringRepresentation),
                excludePrivateIPs: excludePrivate, dnsServers: original.interface.dns.map(\.stringRepresentation), oldDNSServers: nil)
            peers[0].allowedIPs = updated.compactMap(IPAddressRange.init(from:))
            config = TunnelConfiguration(name: original.name, interface: original.interface, peers: peers)
        }
        if option == originalOption && config == original { dismiss(); return }
        saving = true
        manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: option) { problem in
            saving = false
            if let problem { error = problem.alertText.message } else { dismiss() }
        }
    }
}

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
