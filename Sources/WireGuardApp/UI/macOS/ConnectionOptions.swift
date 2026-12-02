// SPDX-License-Identifier: MIT
import NetworkExtension
import SwiftUI

struct ConnectionOptions: View {
    @ObservedObject var manager: TunnelsManager
    let tunnel: TunnelContainer
    // These snapshots must survive SwiftUI rebuilding the view while the sheet is open.
    @State private var original: TunnelConfiguration?
    @State private var originalOption: ActivateOnDemandOption
    @State private var routeState: (available: Bool, enabled: Bool)

    @Environment(\.dismiss) private var dismiss
    @State private var ethernet: Bool
    @State private var wifi: Bool
    @State private var ssidRule: ActivateOnDemandViewModel.OnDemandSSIDOption
    @State private var networks: String
    @State private var excludePrivate: Bool
    @State private var saving = false
    @State private var error: String?

    init(manager: TunnelsManager, tunnel: TunnelContainer) {
        self.manager = manager
        self.tunnel = tunnel
        _originalOption = State(initialValue: tunnel.onDemandOption)
        let config = tunnel.tunnelConfiguration
        _original = State(initialValue: config.map { TunnelConfiguration(name: $0.name, interface: $0.interface, peers: $0.peers) })
        let model = ActivateOnDemandViewModel(tunnel: tunnel)
        _ethernet = State(initialValue: model.isNonWiFiInterfaceEnabled)
        _wifi = State(initialValue: model.isWiFiInterfaceEnabled)
        _ssidRule = State(initialValue: model.ssidOption)
        _networks = State(initialValue: model.selectedSSIDs.joined(separator: "\n"))
        let allowed = Set(config?.peers.first?.allowedIPs.map(\.stringRepresentation) ?? [])
        let (available, enabled) = TunnelViewModel.PeerData.excludePrivateIPsFieldStates(isSinglePeer: config?.peers.count == 1, allowedIPs: allowed)
        _routeState = State(initialValue: (available, enabled))
        _excludePrivate = State(initialValue: enabled)
    }

    // One SSID per line preserves commas and spaces in network names.
    private var ssids: [String] { networks.components(separatedBy: .newlines).filter { !$0.isEmpty } }
    private var needsSSID: Bool { wifi && ssidRule != .anySSID && ssids.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("macSettingsOptions")).font(.title2.bold())
                Text(tunnel.name).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 20)
            SettingsForm {
                SettingsSection("tunnelSectionTitleOnDemand") {
                    Toggle(tr("tunnelOnDemandEthernet"), isOn: $ethernet).accessibilityIdentifier("on-demand-ethernet")
                    Toggle(tr("tunnelOnDemandWiFi"), isOn: $wifi).accessibilityIdentifier("on-demand-wifi")
                    if wifi {
                        Picker(tr("tunnelOnDemandSSIDsKey"), selection: $ssidRule) {
                            ForEach([ActivateOnDemandViewModel.OnDemandSSIDOption.anySSID, .onlySpecificSSIDs, .exceptSpecificSSIDs], id: \.self) { rule in
                                Text(rule.localizedUIString).tag(rule)
                            }
                        }
                        if ssidRule != .anySSID {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tr("macSettingsNetworksHint")).font(.caption).foregroundStyle(.secondary)
                                TextEditor(text: $networks)
                                    .frame(minHeight: 46)
                                    .accessibilityLabel(tr("macSettingsNetworksHint"))
                                    .accessibilityIdentifier("on-demand-networks")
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
                    .disabled(needsSSID || original == nil)
            }.padding(16).background(.bar)
        }
        .disabled(saving).interactiveDismissDisabled(saving)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 385, idealHeight: 425)
        .onAppear { if original == nil { error = tr("configurationUnavailable") } }
    }

    private func save() {
        guard !saving, !needsSSID, let original else { return }
        guard tunnel.isTunnelAvailableToUser else { error = tr("configurationUnavailable"); return }
        guard manager.tunnels.contains(tunnel), tunnel.tunnelConfiguration == original, tunnel.onDemandOption == originalOption else {
            error = NEVPNError(.configurationStale).localizedUIString
            return
        }
        let model = ActivateOnDemandViewModel()
        model.isNonWiFiInterfaceEnabled = ethernet
        model.isWiFiInterfaceEnabled = wifi
        model.ssidOption = ssidRule
        model.selectedSSIDs = ssids

        var config = original
        if routeState.available && excludePrivate != routeState.enabled {
            var peers = original.peers
            let updated = TunnelViewModel.PeerData.modifiedAllowedIPs(currentAllowedIPs: peers[0].allowedIPs.map(\.stringRepresentation),
                excludePrivateIPs: excludePrivate, dnsServers: original.interface.dns.map(\.stringRepresentation), oldDNSServers: nil)
            peers[0].allowedIPs = updated.compactMap(IPAddressRange.init(from:))
            config = TunnelConfiguration(name: original.name, interface: original.interface, peers: peers)
        }
        let option = model.toOnDemandOption()
        if option == originalOption && config == original { dismiss(); return }
        saving = true
        manager.modify(tunnel: tunnel, tunnelConfiguration: config, onDemandOption: option) { problem in
            saving = false
            if let problem { error = problem.alertText.message } else { dismiss() }
        }
    }
}
