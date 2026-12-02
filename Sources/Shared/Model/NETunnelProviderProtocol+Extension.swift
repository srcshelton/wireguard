// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import NetworkExtension

enum PacketTunnelProviderError: String, Error {
    case savedProtocolConfigurationIsInvalid
    case dnsResolutionFailure
    case couldNotStartBackend
    case couldNotDetermineFileDescriptor
    case couldNotSetNetworkSettings
}

extension NETunnelProviderProtocol {
    static func updated(configuration: TunnelConfiguration, existing: NEVPNProtocol?) -> NETunnelProviderProtocol? {
        guard let name = configuration.name, let appId = Bundle.main.bundleIdentifier else { return nil }
        let providerId = "\(appId).network-extension"
        let proto: NETunnelProviderProtocol
        if let existing {
            guard let copy = existing.copy() as? NETunnelProviderProtocol,
                  copy.providerBundleIdentifier == providerId else { return nil }
            proto = copy
        } else {
            proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = providerId
        }
        guard let reference = Keychain.makeReference(containing: configuration.asWgQuickConfig(), called: name) else { return nil }
        proto.passwordReference = reference
        var settings = proto.providerConfiguration ?? [:]
        settings.removeValue(forKey: "WgQuickConfig")
        #if os(macOS)
        settings["UID"] = getuid()
        #endif
        proto.providerConfiguration = settings
        let endpoints = configuration.peers.compactMap { $0.endpoint }
        proto.serverAddress = endpoints.count == 1 ? endpoints[0].stringRepresentation :
            (endpoints.isEmpty ? "Unspecified" : "Multiple endpoints")
        return proto
    }

    func asTunnelConfiguration(called name: String? = nil) -> TunnelConfiguration? {
        if let passwordReference = passwordReference {
            guard let config = Keychain.openReference(called: passwordReference) else { return nil }
            return try? TunnelConfiguration(fromWgQuickConfig: config, called: name)
        }
        if let oldConfig = providerConfiguration?["WgQuickConfig"] as? String {
            return try? TunnelConfiguration(fromWgQuickConfig: oldConfig, called: name)
        }
        return nil
    }

    func destroyConfigurationReference() {
        guard let ref = passwordReference else { return }
        Keychain.deleteReference(called: ref)
    }

    func verifyConfigurationReference() -> Bool {
        guard let ref = passwordReference else { return false }
        return Keychain.verifyReference(called: ref)
    }
}
