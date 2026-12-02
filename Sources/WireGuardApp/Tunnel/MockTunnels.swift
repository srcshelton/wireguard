// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import NetworkExtension

// Ephemeral profiles for the simulator and local preview.

#if WG_PREVIEW || targetEnvironment(simulator)
class MockTunnels {
    // Reserved examples stay inside the preview's in-memory manager.
    private static let profiles = [
        (name: "Home", host: "home.example.net", subnet: 24, domain: "home.arpa"),
        (name: "Office", host: "office.example.net", subnet: 37, domain: "office.example"),
        (name: "Studio", host: "studio.example.net", subnet: 45, domain: "studio.example"),
        (name: "Travel", host: "travel.example.net", subnet: 52, domain: ""),
        (name: "demo", host: "demo.example.net", subnet: 80, domain: "")
    ]

    static func createMockTunnels() -> [NETunnelProviderManager] {
        return profiles.compactMap { profile -> NETunnelProviderManager? in
            guard let key = PrivateKey.generate(), let peerKey = PrivateKey.generate() else { return nil }
            let tunnelName = profile.name
            var interface = InterfaceConfiguration(privateKey: key)
            interface.addresses = [IPAddressRange(from: "10.\(profile.subnet).0.2/32")!]
            interface.dns = [DNSServer(from: "10.\(profile.subnet).0.1")!]
            if let domain = DNSMatchDomain(profile.domain) { interface.dnsMatchDomains = [domain] }

            var peer = PeerConfiguration(publicKey: peerKey.publicKey)
            peer.endpoint = Endpoint(from: "\(profile.host):51820")
            peer.allowedIPs = [IPAddressRange(from: profile.domain.isEmpty ? "0.0.0.0/0" : "10.\(profile.subnet).0.0/24")!]

            let tunnelConfiguration = TunnelConfiguration(name: tunnelName, interface: interface, peers: [peer])

            let tunnelProviderManager = NETunnelProviderManager()
            tunnelProviderManager.cacheConfiguration(tunnelConfiguration)
            tunnelProviderManager.localizedDescription = tunnelConfiguration.name
            tunnelProviderManager.isEnabled = true

            return tunnelProviderManager
        }
    }
}
#endif
