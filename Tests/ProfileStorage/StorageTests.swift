// SPDX-License-Identifier: MIT
import Foundation
import NetworkExtension
import os.log

// These doubles are linked only into the command-line regression test.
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

    static func main() throws {
        verifyWiFiRules()
        let initial = TunnelConfiguration(name: "test", interface: InterfaceConfiguration(privateKey: PrivateKey()), peers: [])
        let replacement = TunnelConfiguration(name: "renamed", interface: InterfaceConfiguration(privateKey: PrivateKey()), peers: [])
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
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("profiles.zip")
        let inputs = [(fileName: "first.conf", contents: Data("first".utf8)), (fileName: "second.conf", contents: Data("second".utf8))]
        try ZipArchive.archive(inputs: inputs, to: archive)
        let restored = try ZipArchive.unarchive(url: archive, requiredFileExtensions: ["conf"])
        precondition(restored.map(\.contents) == inputs.map(\.contents))
        let mode = try FileManager.default.attributesOfItem(atPath: archive.path)[.posixPermissions] as? Int
        precondition(mode == 0o600)
        let before = try Data(contentsOf: archive)
        do {
            try ZipArchive.archive(inputs: [inputs[0], inputs[0]], to: archive)
            preconditionFailure("Accepted ambiguous duplicate archive entries")
        } catch is ZipArchiveError {}
        let after = try Data(contentsOf: archive)
        precondition(before == after)
        print("Profile storage and archive tests passed")
    }
}
