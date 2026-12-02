// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation
import Network

#if SWIFT_PACKAGE
import WireGuardKitC
#endif

/// An ASCII resolver suffix in canonical form. Use A-labels for internationalized names.
public struct DNSMatchDomain: Hashable {
    public let stringRepresentation: String

    public init?(_ value: String) {
        guard value.withCString({ wg_valid_dns_domain($0, value.utf8.count) }) else { return nil }
        let unrooted = value.hasSuffix(".") ? value.dropLast() : value[...]
        stringRepresentation = unrooted.lowercased()
    }
}

public struct InterfaceConfiguration {
    public var privateKey: PrivateKey
    public var addresses = [IPAddressRange]()
    public var listenPort: UInt16?
    public var mtu: UInt16?
    public var dns = [DNSServer]()
    public var dnsSearch = [String]()
    public var dnsMatchDomains = [DNSMatchDomain]()

    public init(privateKey: PrivateKey) {
        self.privateKey = privateKey
    }
}

extension InterfaceConfiguration: Equatable {
    public static func == (lhs: InterfaceConfiguration, rhs: InterfaceConfiguration) -> Bool {
        let lhsAddresses = lhs.addresses.filter { $0.address is IPv4Address } + lhs.addresses.filter { $0.address is IPv6Address }
        let rhsAddresses = rhs.addresses.filter { $0.address is IPv4Address } + rhs.addresses.filter { $0.address is IPv6Address }

        return lhs.privateKey == rhs.privateKey &&
            lhsAddresses == rhsAddresses &&
            lhs.listenPort == rhs.listenPort &&
            lhs.mtu == rhs.mtu &&
            lhs.dns == rhs.dns &&
            lhs.dnsSearch == rhs.dnsSearch &&
            lhs.dnsMatchDomains == rhs.dnsMatchDomains
    }
}
