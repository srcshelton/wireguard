// SPDX-License-Identifier: MIT
import Foundation
import NetworkExtension

private final class FailingProvider: AdapterTunnelProvider {
    var interfaceName: String?
    var reasserting = false
    private(set) var appliedSettings: NEPacketTunnelNetworkSettings?
    private(set) var failure: Error?
    var delayCompletion = false
    var pending: (@Sendable (Error?) -> Void)?

    func setTunnelNetworkSettings(_ settings: NETunnelNetworkSettings?, completionHandler: (@Sendable (Error?) -> Void)? = nil) {
        appliedSettings = settings as? NEPacketTunnelNetworkSettings
        if delayCompletion { pending = completionHandler } else { completionHandler?(NEVPNError(.configurationReadWriteFailed)) }
    }

    func cancelTunnelWithError(_ error: Error?) {
        failure = error
    }
}

@main
private enum RecoveryTests {
    static func main() {
        let provider = FailingProvider()
        let adapter = WireGuardAdapter(provider: provider) { _, _ in }
        var interface = InterfaceConfiguration(privateKey: PrivateKey())
        interface.dns = [DNSServer(from: "192.0.2.53")!]
        interface.dnsMatchDomains = [DNSMatchDomain("lab.test")!]
        let configuration = TunnelConfiguration(name: "Recovery", interface: interface, peers: [])
        adapter.resumeBackend(using: PacketTunnelSettingsGenerator(tunnelConfiguration: configuration, resolvedEndpoints: []))
        precondition(provider.appliedSettings?.dnsSettings?.matchDomains == ["lab.test"])
        guard let failure = provider.failure as? WireGuardAdapterError,
              case .setNetworkSettings(let cause) = failure,
              (cause as? NEVPNError)?.code == .configurationReadWriteFailed else {
            preconditionFailure("A failed resume must terminate the provider session with its settings error")
        }
        let delayedProvider = FailingProvider()
        delayedProvider.delayCompletion = true
        let updating = WireGuardAdapter(provider: delayedProvider) { _, _ in }
        do {
            try updating.applyUpdatedNetworkSettings(NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1"))
            preconditionFailure("An unacknowledged network settings update unexpectedly succeeded")
        } catch WireGuardAdapterError.setNetworkSettings(let cause) {
            precondition((cause as? URLError)?.code == .timedOut)
        } catch {
            preconditionFailure("Unexpected settings failure")
        }
        precondition(delayedProvider.failure != nil)
        delayedProvider.pending?(nil)
        print("Packet-tunnel resume and late-settings completion tests passed")
    }
}
