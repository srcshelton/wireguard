// SPDX-License-Identifier: MIT
import Foundation
import NetworkExtension
import os.log

// These doubles are linked only into the command-line regression test.
struct Logger {
    static let global: Logger? = nil

    func log(message: String) {}
}

enum Keychain {
    static var items = [Data: String]()
    static var failWrite = false
    static func makeReference(containing value: String, called name: String) -> Data? {
        guard !failWrite else { return nil }
        let ref = Data(UUID().uuidString.utf8)
        items[ref] = value
        return ref
    }
    static func openReference(called ref: Data) -> String? { items[ref] }
    static func verifyReference(called ref: Data) -> Bool { items[ref] != nil }
    static func deleteReference(called ref: Data) { items.removeValue(forKey: ref) }
}
func wg_log(_ level: OSLogType, message: String) {}
func wg_log(_ level: OSLogType, staticMessage: StaticString) {}

private final class TestManager: NETunnelProviderManager, @unchecked Sendable {
    var writeError: Error?
    override func saveToPreferences(completionHandler: (@Sendable (Error?) -> Void)? = nil) { completionHandler?(writeError) }
    override func removeFromPreferences(completionHandler: (@Sendable (Error?) -> Void)? = nil) { completionHandler?(writeError) }
}

private final class MixedImport: TunnelsManager {
    override func add(tunnelConfiguration: TunnelConfiguration, onDemandOption: ActivateOnDemandOption = .off,
                      completionHandler: @escaping (Result<TunnelContainer, TunnelsManagerError>) -> Void) {
        if tunnelConfiguration.name == "test" { completionHandler(.failure(.configurationUnavailable)) }
        else { completionHandler(.success(tunnel(at: 0))) }
    }
}

@main
private enum CheckStorage {
    static func verifyWiFiRules() {
        // Exercise the same selection model and ordered system rules the editor saves.
        let names = ["Studio, 5 GHz", " Office ", "自宅"]
        for except in [false, true] {
            for ethernet in [false, true] {
                let model = ActivateOnDemandViewModel()
                model.isWiFiInterfaceEnabled = true
                model.isNonWiFiInterfaceEnabled = ethernet
                model.ssidOption = except ? .exceptSpecificSSIDs : .onlySpecificSSIDs
                model.selectedSSIDs = [names[0], ""] + names
                let option = model.toOnDemandOption()
                let rulesManager = NETunnelProviderManager()
                option.apply(on: rulesManager)
                let rules = rulesManager.onDemandRules!
                precondition(rules.count == 3 && rules[0].ssidMatch == names)
                precondition(rules[0].interfaceTypeMatch == .wiFi && rules[0].action == (except ? .disconnect : .connect))
                precondition(rules[1].interfaceTypeMatch == .wiFi && rules[1].ssidMatch == nil && rules[1].action == (except ? .connect : .disconnect))
                precondition(rules[2].interfaceTypeMatch == .ethernet && rules[2].action == (ethernet ? .connect : .disconnect))
                precondition(ActivateOnDemandOption(from: rulesManager) == option)
            }
        }

        let provider = TestManager()
        ActivateOnDemandOption.off.apply(on: provider)
        precondition(provider.onDemandRules == nil && !provider.isOnDemandEnabled)
    }

    static func verifyProfileOptions(_ original: TunnelConfiguration) {
        let unchanged = ActivateOnDemandOption.wiFiInterfaceOnly(.exceptSpecificSSIDs(["Lab, East", "Lab, East"]))
        let draft = ConfigurationEditorDraft(original, onDemand: unchanged)
        precondition(draft.onDemand.option == unchanged)
        precondition(ConfigurationEditorDraft(nil).onDemand.option == .off)
        let blank = draft.onDemand.addNetwork()
        precondition(draft.onDemand.addNetwork() == blank && draft.onDemand.option == unchanged)
        draft.onDemand.updateNetwork(blank, to: " Lab West ")
        draft.onDemand.nonWiFi = true
        precondition(draft.onDemand.option == .anyInterface(.exceptSpecificSSIDs(["Lab, East", " Lab West "])))
        draft.onDemand.networks.removeAll()
        precondition(draft.onDemand.needsNetwork)
        draft.onDemand.wifi = false
        precondition(!draft.onDemand.needsNetwork && draft.onDemand.option == .nonWiFiInterfaceOnly)
        precondition(draft.routingPeer == nil)
        let peer = draft.peerRows[0]
        draft.field(.allowedIPs, of: peer).wrappedValue = "0.0.0.0/0, 3fff:1::/64"
        draft.dnsList(servers: true).wrappedValue = "10.8.0.53"
        precondition(draft.routingPeer === peer)
        draft.setPrivateRangeExclusion(true)
        guard case .saved(let routed) = draft.validated() else { preconditionFailure("Invalid routing draft") }
        let expected = ["3fff:1::/64"] + TunnelViewModel.PeerData.ipv4DefaultRouteModRFC1918String + ["10.8.0.53/32"]
        precondition(routed.peers[0].allowedIPs.map(\.stringRepresentation) == expected)
        precondition(original.peers[0].allowedIPs.map(\.stringRepresentation) == ["3fff:1::/64"])
        draft.dnsList(servers: true).wrappedValue = "10.8.0.54"
        precondition(peer[.allowedIPs].contains("10.8.0.54/32") && !peer[.allowedIPs].contains("10.8.0.53/32"))
        draft.setPrivateRangeExclusion(false)
        precondition(peer[.allowedIPs] == "3fff:1::/64, 0.0.0.0/0")
        draft.replace(with: routed)
        precondition(draft.onDemand.option == .nonWiFiInterfaceOnly && draft.routingPeer?.excludePrivateIPsValue == true)

        let ipv6Route = "3fff:1::54/128"
        draft.field(.allowedIPs, of: draft.peerRows[0]).wrappedValue = "0.0.0.0/0, " + ipv6Route
        draft.dnsList(servers: true).wrappedValue = "10.8.0.53, 192.0.2.53, 3fff:1::54"
        draft.setPrivateRangeExclusion(true)
        let expectedPrivateRoutes = [ipv6Route] + TunnelViewModel.PeerData.ipv4DefaultRouteModRFC1918String + ["10.8.0.53/32"]
        precondition(draft.peerRows[0][.allowedIPs].splitToArray(trimmingCharacters: .whitespacesAndNewlines) == expectedPrivateRoutes)
        draft.dnsList(servers: true).wrappedValue = "10.8.0.54, 3fff:1::99"
        draft.setPrivateRangeExclusion(false)
        precondition(draft.peerRows[0][.allowedIPs] == ipv6Route + ", 0.0.0.0/0")

        // Both sets must partition the complete IPv4 address space without gaps or overlap.
        let all = TunnelViewModel.PeerData.excludedIPv4Ranges + TunnelViewModel.PeerData.ipv4DefaultRouteModRFC1918String
        let ranges: [(start: UInt64, count: UInt64)] = all.map { cidr in
            let network = IPAddressRange(from: cidr)!
            precondition(network.address.rawValue.count == 4)
            let start = network.address.rawValue.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            return (start, UInt64(1) << (32 - Int(network.networkPrefixLength)))
        }
        var next: UInt64 = 0
        for range in ranges.sorted(by: { $0.start < $1.start }) {
            precondition(range.start == next && range.start % range.count == 0)
            next += range.count
        }
        precondition(next == UInt64(1) << 32)
    }

    static func verifyEditorAndSourceValidation(_ original: TunnelConfiguration) {
        enum Field {
            case interface(TunnelViewModel.InterfaceField)
            case peer(TunnelViewModel.PeerField)
        }
        struct Check {
            let key: String
            let field: Field
            let examples: [(String, Bool)]
        }
        let checks = [
            Check(key: "ListenPort", field: .interface(.listenPort), examples: [("0", true), ("65535", true), ("65536", false), ("-1", false)]),
            Check(key: "MTU", field: .interface(.mtu), examples: [("0", true), ("575", false), ("576", true), ("65535", true), ("65536", false)]),
            Check(key: "Address", field: .interface(.addresses), examples: [("192.0.2.2/33", false), ("3fff:1::2/129", false)]),
            Check(key: "AllowedIPs", field: .peer(.allowedIPs), examples: [("0.0.0.0/0, ::/0", true), ("192.0.2.0/37", false)]),
            Check(key: "PersistentKeepalive", field: .peer(.persistentKeepAlive), examples: [("0", true), ("65535", true), ("65536", false), ("1.5", false)]),
            Check(key: "Endpoint", field: .peer(.endpoint), examples: [("vpn.example:51820", true), ("192.0.2.1:1", true), ("[3fff:1::1]:65535", true),
                                                                      (":51820", false), ("[bad]:51820", false), ("[3fff:1::1]:65536", false)])
        ]
        for check in checks {
            for (value, valid) in check.examples {
                let key = check.key
                let draft = ConfigurationEditorDraft(original)
                var source = "[Interface]\nPrivateKey = " + original.interface.privateKey.base64Key + "\n"
                switch check.field {
                case .interface(let entry): draft.field(entry).wrappedValue = value
                case .peer(let entry):
                    draft.field(entry, of: draft.peerRows[0]).wrappedValue = value
                    source += "[Peer]\nPublicKey = " + original.peers[0].publicKey.base64Key + "\n"
                }
                let parsed = try? TunnelConfiguration(fromWgQuickConfig: source + key + " = " + value)
                precondition((parsed != nil) == valid, "Unexpected source validation for \(key) = \(value)")
                if case .saved = draft.validated() {
                    precondition(valid, "Editor accepted invalid \(key) = \(value)")
                } else {
                    precondition(!valid, "Editor rejected valid \(key) = \(value)")
                }
            }
        }
    }

    static func verifyEditorTransfer(in directory: URL) throws {
        guard let key = PrivateKey.generate(), let other = PrivateKey.generate() else {
            preconditionFailure("Key generation failed")
        }
        var peer = PeerConfiguration(publicKey: other.publicKey)
        peer.endpoint = Endpoint(from: "office.example:51820")
        peer.allowedIPs = [IPAddressRange(from: "3fff:1::/64")!]
        peer.preSharedKey = PreSharedKey(rawValue: other.rawValue)
        let original = TunnelConfiguration(name: "Imported", interface: InterfaceConfiguration(privateKey: key), peers: [peer])
        verifyProfileOptions(original)
        verifyEditorAndSourceValidation(original)
        let choices = ConfigurationArchiveChoices([nil, original, nil])
        precondition(choices.profiles == [original] && choices.skipped == 2)
        precondition(ConfigurationArchiveChoices([nil]).profiles.isEmpty)
        let draft = ConfigurationEditorDraft(original)
        let pending = draft.addPeer()
        precondition(draft.addPeer() === pending && draft.isBlankPeer(pending))
        precondition(draft.model.peersData.count == 1)
        guard case .saved(let untouched) = draft.validated(), untouched == original else {
            preconditionFailure("A blank peer changed the saved configuration")
        }
        draft.field(.endpoint, of: pending).wrappedValue = "other.example:51820"
        precondition(!draft.isBlankPeer(pending) && draft.model.peersData.count == 2)
        guard case .error = draft.validated() else { preconditionFailure("Accepted a partially filled peer without its key") }
        draft.field(.endpoint, of: pending).wrappedValue = ""
        precondition(draft.isBlankPeer(pending) && draft.model.peersData.count == 1)
        draft.remove(pending)
        draft.field(.addresses).wrappedValue = "192.0.2.20/32, 3fff:1::20/128"
        draft.dnsList(servers: true).wrappedValue = "192.0.2.53, 3fff:1::53"
        draft.dnsList(servers: false).wrappedValue = "office.example, lab.example"
        draft.field(.dnsMatchDomains).wrappedValue = "office.example"
        guard case .saved(let edited) = draft.validated() else { preconditionFailure("Valid editor changes rejected") }
        precondition(edited.interface.dns.map(\.stringRepresentation) == ["192.0.2.53", "3fff:1::53"])
        precondition(edited.interface.dnsSearch == ["office.example", "lab.example"])
        draft.dnsList(servers: true).wrappedValue = "invalid-server.example"
        guard case .error = draft.validated() else { preconditionFailure("Accepted a hostname as a DNS server") }
        draft.replace(with: edited)
        precondition(draft.dnsList(servers: false).wrappedValue == "office.example, lab.example")

        var rows = ConfigurationListRows("192.0.2.53, 3fff:1::53")
        let first = rows.entries[0].id
        let second = rows.entries[1].id
        let blank = rows.append()
        precondition(rows.append() == blank && rows.entries.count == 3)
        precondition(rows.value == "192.0.2.53, 3fff:1::53")
        let last = rows.edit(first, text: "192.0.2.54, \r\n\t3fff:1::54   ")
        precondition(rows.entries.map(\.id) == [first, last!, second, blank])
        rows.synchronize(rows.value)
        precondition(rows.entries.last?.id == blank)
        rows.remove(last!)
        rows.remove(first)
        precondition(rows.value == "3fff:1::53")
        rows.synchronize("192.0.2.55, 3fff:1::53")
        precondition(rows.entries.last?.id == second)
        let third = rows.edit(second, text: "3fff:1::53 192.0.2.56")
        precondition(third != nil && rows.entries.count == 3)
        precondition(rows.value == "192.0.2.55, 3fff:1::53, 192.0.2.56")
        let next = rows.edit(third!, text: "192.0.2.56,")
        precondition(next != nil && rows.entries.count == 4)
        _ = rows.edit(next!, text: "   ")
        precondition(rows.entries.count == 4 && rows.entries.last?.text == "")
        _ = rows.edit(second, text: "")
        precondition(rows.entries.count == 3 && rows.append() == second)
        precondition(rows.value == "192.0.2.55, 192.0.2.56")
        let url = directory.appendingPathComponent("Imported.conf")
        try ProfileConfigurationFile(edited).privateFile.write(to: url, options: .atomic, originalContentsURL: nil)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        precondition(mode == 0o600)
        let imported = try ProfileConfigurationFile.read(from: url)
        precondition(imported == edited && imported.peers == [peer] && imported.interface.privateKey == key)
        for ext in ["txt", "conf", "b64", "B64"] {
            let encoded = directory.appendingPathComponent("Wrapped." + ext)
            try Data(edited.asWgQuickConfig().utf8).base64EncodedData().write(to: encoded)
            let restored = try ProfileConfigurationFile.read(from: encoded)
            precondition(restored.name == "Wrapped" && restored.interface.privateKey == key && restored.peers == [peer])
        }
        let plainB64 = directory.appendingPathComponent("Plain.B64")
        try Data(edited.asWgQuickConfig().utf8).write(to: plainB64)
        do {
            _ = try ProfileConfigurationFile.read(from: plainB64)
            preconditionFailure("Accepted an unencoded .b64 profile")
        } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
        let unsupportedFile = directory.appendingPathComponent("Wrapped.log")
        try Data(edited.asWgQuickConfig().utf8).base64EncodedData().write(to: unsupportedFile)
        do {
            _ = try ProfileConfigurationFile.read(from: unsupportedFile)
            preconditionFailure("Decoded Base64 outside the supported profile extensions")
        } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
        let oversize = directory.appendingPathComponent("large.txt")
        try Data(count: ProfileConfigurationReader.byteLimit + 1).write(to: oversize)
        do {
            _ = try ProfileConfigurationFile.read(from: oversize)
            preconditionFailure("Accepted oversized loose input")
        } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
        precondition(original.interface.addresses.isEmpty)
        precondition(!ProfileConfigurationFile.suggestedName(for: "../Folder/Test").contains("/"))
        try Data("invalid input".utf8).write(to: url)
        do {
            _ = try ProfileConfigurationFile.read(from: url)
            preconditionFailure("Malformed configuration imported")
        } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
    }

    static func verifyPeerOrderingAndActivationFailure() throws {
        let provider = TestManager()
        let key = PrivateKey()
        let first = PrivateKey().publicKey
        let second = PrivateKey().publicKey
        func source(_ peers: [PublicKey]) throws -> TunnelConfiguration {
            let sections = peers.map { "[Peer]\nPublicKey = \($0.base64Key)\nAllowedIPs = 192.0.2.0/24" }
            return try TunnelConfiguration(fromWgQuickConfig: (["[Interface]\nPrivateKey = \(key.base64Key)"] + sections).joined(separator: "\n"), called: "ordered")
        }
        let original = try source([first, second])
        let reordered = try source([second, first])
        precondition(provider.setTunnelConfiguration(original))
        provider.isEnabled = false
        var registrations = [provider]
        let manager = TunnelsManager(tunnelProviders: [provider]) { $0(registrations, nil) }
        let tunnel = manager.tunnel(at: 0)
        provider.writeError = NEVPNError(.configurationReadWriteFailed)
        // The failed preference write returns before any VPN session is started.
        manager.startActivation(of: tunnel)
        precondition(tunnel.status == .inactive && !provider.isEnabled)
        provider.writeError = nil
        manager.modify(tunnel: tunnel, tunnelConfiguration: reordered, onDemandOption: .off) { precondition($0 == nil) }
        let stored = (provider.protocolConfiguration as? NETunnelProviderProtocol)?.asTunnelConfiguration()
        precondition(stored?.peers.map(\.publicKey) == [second, first])
        registrations = []
        manager.remove(tunnel: tunnel) { precondition($0 == nil) }
    }

    static func main() throws {
        verifyWiFiRules()
        let initial = TunnelConfiguration(name: "test", interface: InterfaceConfiguration(privateKey: PrivateKey()), peers: [])
        let replacement = TunnelConfiguration(name: "renamed", interface: InterfaceConfiguration(privateKey: PrivateKey()), peers: [])
        try verifyPeerOrderingAndActivationFailure()
        let provider = TestManager()
        precondition(provider.setTunnelConfiguration(initial))
        let original = provider.protocolConfiguration!.passwordReference!
        var readFails = true
        var registrations = [provider]
        let manager = TunnelsManager(tunnelProviders: [provider]) { completion in
            completion(readFails ? nil : registrations, readFails ? NEVPNError(.configurationReadWriteFailed) : nil)
        }
        let tunnel = manager.tunnel(at: 0)
        manager.reload()
        precondition(manager.numberOfTunnels() == 1 && Keychain.items.count == 1)

        func modify(expectSuccess: Bool) {
            var called = false
            manager.modify(tunnel: tunnel, tunnelConfiguration: replacement, onDemandOption: .off) { error in
                called = true
                precondition((error == nil) == expectSuccess)
            }
            precondition(called)
        }
        Keychain.failWrite = true
        modify(expectSuccess: false)
        precondition(Keychain.items[original] != nil && tunnel.tunnelConfiguration == initial)
        Keychain.failWrite = false
        provider.writeError = NEVPNError(.configurationStale)
        modify(expectSuccess: false)
        precondition(tunnel.name == "test" && tunnel.tunnelConfiguration == initial)
        precondition(provider.protocolConfiguration!.passwordReference == original && Keychain.items.count == 1)
        manager.remove(tunnel: tunnel) { precondition($0 != nil) }
        precondition(Keychain.items[original] != nil && manager.numberOfTunnels() == 1)

        provider.writeError = nil
        readFails = false
        modify(expectSuccess: true)
        precondition(tunnel.name == "renamed" && Keychain.items.count == 1 && Keychain.items[original] == nil)
        manager.reload()
        precondition(manager.tunnel(at: 0) === tunnel)
        registrations = []
        manager.remove(tunnel: tunnel) { precondition($0 == nil) }
        precondition(Keychain.items.isEmpty && manager.numberOfTunnels() == 0)
        // macOS can return a registration owned by another local account.
        precondition(provider.setTunnelConfiguration(initial))
        let foreign = provider.protocolConfiguration as! NETunnelProviderProtocol
        foreign.providerConfiguration = ["UID": getuid() &+ 1]
        provider.protocolConfiguration = foreign
        registrations = [provider]
        manager.reload()
        let other = manager.tunnel(at: 0)
        precondition(!other.isTunnelAvailableToUser && other.tunnelConfiguration == nil)
        other.getRuntimeTunnelConfiguration { precondition($0 == nil) }
        manager.remove(tunnel: other) { precondition($0 != nil) }
        manager.modify(tunnel: other, tunnelConfiguration: replacement, onDemandOption: .off) { precondition($0 != nil) }
        manager.setOnDemandEnabled(true, on: other) { precondition($0 != nil) }
        precondition(manager.numberOfTunnels() == 1 && Keychain.items.count == 1)
        do {
            _ = try manager.configurationsForExport()
            preconditionFailure("Exported another account's profile")
        } catch TunnelsManagerError.configurationUnavailable {}
        foreign.passwordReference = nil
        foreign.providerConfiguration = ["WgQuickConfig": initial.asWgQuickConfig()]
        provider.protocolConfiguration = foreign
        precondition(!other.isTunnelAvailableToUser)

        let shared = TestManager()
        precondition(shared.setTunnelConfiguration(initial))
        let keep = shared.protocolConfiguration!.passwordReference!
        let external = TestManager()
        external.protocolConfiguration = shared.protocolConfiguration
        var listed = [shared]
        let local = TunnelsManager(tunnelProviders: [shared]) { $0(listed, nil) }
        listed = [external] // Another process registered it after our initial load.
        local.remove(tunnel: local.tunnel(at: 0)) { precondition($0 == nil) }
        precondition(Keychain.items[keep] != nil)
        let removed = TestManager()
        precondition(removed.setTunnelConfiguration(initial))
        let retired = removed.protocolConfiguration!.passwordReference!
        var enumerations = [([NETunnelProviderManager]?, Error?) -> Void]()
        let retirement = TunnelsManager(tunnelProviders: [removed]) { enumerations.append($0) }
        retirement.remove(tunnel: retirement.tunnel(at: 0)) { precondition($0 == nil) }
        retirement.reload()
        precondition(enumerations.count == 2 && Keychain.items[retired] != nil)
        enumerations[0]([], nil)
        enumerations[1]([], nil)
        precondition(Keychain.items[retired] == nil)
        let activeProvider = TestManager(), nextProvider = TestManager()
        precondition(activeProvider.setTunnelConfiguration(initial))
        precondition(nextProvider.setTunnelConfiguration(replacement))
        activeProvider.isOnDemandEnabled = true
        activeProvider.isEnabled = true
        activeProvider.writeError = NEVPNError(.configurationStale)
        let switching = TunnelsManager(tunnelProviders: [activeProvider, nextProvider]) { $0([activeProvider, nextProvider], nil) }
        let active = switching.tunnel(named: initial.name!)!
        let next = switching.tunnel(named: replacement.name!)!
        active.status = .active
        switching.startActivation(of: next)
        precondition(active.status == .active && next.status == .inactive && switching.waitingTunnel() == nil)
        let mixed = MixedImport(tunnelProviders: [provider]) { $0([], nil) }
        var finished = false
        mixed.addMultiple(tunnelConfigurations: [initial, replacement]) { count, error in
            precondition(count == 1 && error != nil)
            finished = true
        }
        let deadline = Date().addingTimeInterval(3)
        while !finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        precondition(finished)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        try verifyEditorTransfer(in: folder)
        print("Profile storage tests passed")
    }
}
