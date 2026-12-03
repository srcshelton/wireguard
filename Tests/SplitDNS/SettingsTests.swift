// SPDX-License-Identifier: MIT
#if os(macOS)
import AppKit
#else
import Foundation
#endif
import NetworkExtension

private struct CheckFailure: Error {
    let message: String
}

private func check(_ assertion: @autoclosure () throws -> Bool, line: UInt = #line) throws {
    guard try assertion() else { throw CheckFailure(message: "Split DNS check failed on line \(line)") }
}

@main
private enum SettingsTests {
    @MainActor static func main() {
        do {
            try verify()
        } catch {
            FileHandle.standardError.write(Data("DNS tests failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor static func verify() throws {
        #if os(macOS)
        let source = "# café 🚲\r\n[Interface]\r\nDNSMatchDomains = internal.example\r\nListenPort = nope\r\nBogus = 1\r\n"
        let storage = NSTextStorage(string: source)
        let sourceString = source as NSString
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        ConfigurationSyntax.apply(to: storage, font: font)
        try check(storage.string == source)
        let invalid = sourceString.range(of: "nope")
        try check(storage.attribute(.underlineStyle, at: invalid.location, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        try check(storage.attribute(.underlineStyle, at: sourceString.range(of: "Bogus").location, effectiveRange: nil) != nil)
        try check(storage.attribute(.underlineStyle, at: sourceString.range(of: "internal.example").location, effectiveRange: nil) == nil)
        try check(storage.attribute(.foregroundColor, at: sourceString.range(of: "[Interface]").location, effectiveRange: nil) as? NSColor == .systemTeal)
        storage.replaceCharacters(in: invalid, with: "51820")
        ConfigurationSyntax.apply(to: storage, font: font)
        try check(storage.attribute(.underlineStyle, at: invalid.location, effectiveRange: nil) == nil)

        #endif

        let key = Data(repeating: 0x37, count: 32).base64EncodedString() // Offline test fixture.
        func profile(_ fields: String) throws -> TunnelConfiguration {
            try TunnelConfiguration(fromWgQuickConfig: "[Interface]\nPrivateKey = \(key)\n" + fields, called: "Test")
        }
        func settings(_ config: TunnelConfiguration) -> NEPacketTunnelNetworkSettings {
            PacketTunnelSettingsGenerator(tunnelConfiguration: config, resolvedEndpoints: config.peers.map { _ in nil }).generateNetworkSettings()
        }

        let noPeers = try profile("Address = 3fff:1::1/128")
        let generator = PacketTunnelSettingsGenerator(tunnelConfiguration: noPeers, resolvedEndpoints: [])
        let replacement = generator.uapiConfiguration().0.split(separator: "\n")
        try check(replacement.contains("replace_peers=true"))
        try check(replacement.contains("listen_port=0"))
        let fixedPort = PacketTunnelSettingsGenerator(tunnelConfiguration: try profile("ListenPort = 51341"), resolvedEndpoints: [])
        try check(fixedPort.uapiConfiguration().0.split(separator: "\n").contains("listen_port=51341"))
        #if os(macOS)
        try check(settings(noPeers).ipv6Settings?.networkPrefixLengths == [128])
        #endif

        let original = try profile("DNS = 192.0.2.53, 3fff:1::53, search.test")
        let legacyDNS = settings(original).dnsSettings
        try check(legacyDNS?.matchDomains == [""])
        try check(legacyDNS?.searchDomains == ["search.test"])
        try check(legacyDNS?.matchDomainsNoSearch == false)
        try check(settings(try profile("")).dnsSettings == nil)
        try check(settings(try profile("DNS = search.test")).dnsSettings?.matchDomains == nil)

        let suffixes = ["lab.test", "second.test", "nested.lab.test"]
        let fields = """
        DNS = 192.0.2.53, 3fff:1::53, search.test
        DNSMatchDomains = Lab.TEST., second.test
        dnsmatchdomains = lab.test, nested.lab.test.
        """
        let split = try profile(fields)
        let dns = settings(split).dnsSettings
        try check(dns?.servers == ["192.0.2.53", "3fff:1::53"])
        try check(dns?.matchDomains == suffixes)
        try check(dns?.searchDomains == ["search.test"])
        try check(dns?.matchDomainsNoSearch == true)
        try check(split.interface != original.interface)
        // Network Extension transfers these settings across a process boundary.
        guard let dns else { throw CheckFailure(message: "Missing tunnel DNS settings") }
        let archive = try NSKeyedArchiver.archivedData(withRootObject: dns, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: NEDNSSettings.self, from: archive)
        try check(decoded?.servers == dns.servers && decoded?.searchDomains == dns.searchDomains)
        try check(decoded?.matchDomains == suffixes && decoded?.matchDomainsNoSearch == true)
        let exported = split.asWgQuickConfig()
        try check(exported.contains("DNSMatchDomains = lab.test, second.test, nested.lab.test\n"))
        try check(try TunnelConfiguration(fromWgQuickConfig: exported, called: "Test") == split)
        let snapshot = try TunnelConfiguration(fromUapiConfig: "private_key=\(split.interface.privateKey.hexKey)\n", basedOn: split)
        try check(snapshot == split)

        let model = TunnelViewModel(tunnelConfiguration: split)
        try check(model.interfaceData[.dnsMatchDomains] == suffixes.joined(separator: ", "))
        model.interfaceData[.dnsMatchDomains] = "Other.TEST."
        guard case .saved(let edited) = model.save() else { throw CheckFailure(message: "Could not save edit") }
        try check(settings(edited).dnsSettings?.matchDomains == ["other.test"])
        try check(model.applyConfiguration(other: original).interfaceChanges[.dnsMatchDomains] == .removed)
        model.interfaceData[.dnsMatchDomains] = "."
        guard case .error = model.save() else { throw CheckFailure(message: "Accepted invalid editor input") }
        try check(model.interfaceData.fieldsWithError.contains(.dnsMatchDomains))

        let label = String(repeating: "a", count: 63)
        let maxSuffix = [label, label, label, String(repeating: "z", count: 61)].joined(separator: ".")
        for valid in ["lab", "in-1.test", "XN--BCHER-KVA.test.", maxSuffix + "."] {
            try check(DNSMatchDomain(valid) != nil)
            try check(!hasHighlightError("DNSMatchDomains = " + valid))
        }
        for invalid in ["", ".", "x..", ".lab", "lab..test", "*.lab", "bad host", "lab.-x", "x-.lab",
                        label + "a", maxSuffix + "b", "192.0.2.3", "3fff:1::1", "bücher.test", "a\0b.test"] {
            try check(DNSMatchDomain(invalid) == nil)
        }
        for fields in ["DNSMatchDomains = lab", "DNS = x.test\nDNSMatchDomains = lab",
                       "DNS = 300.1.2.3, 192.0.2.53\nDNSMatchDomains = lab",
                       "DNS = 192.0.2.53,,x\nDNSMatchDomains = lab",
                       "DNS = 192.0.2.53\nDNSMatchDomains = ",
                       "DNS = 192.0.2.53\nDNSMatchDomains = lab,,test",
                       "DNS = 192.0.2.53\nDNSMatchDomains = lab\nDNSMatchDomains = ",
                       "[Peer]\nDNSMatchDomains = lab"] {
            do {
                _ = try profile(fields)
                throw CheckFailure(message: "Accepted invalid DNS configuration")
            } catch is TunnelConfiguration.ParseError {}
        }
        try check(hasHighlightError("DNSMatchDomains = bad..test"))

        let peer = "\n[Peer]\nPublicKey = \(key)\nAllowedIPs = "
        let full = settings(try profile(fields + peer + "0.0.0.0/0, ::/0"))
        try check(full.ipv4Settings?.includedRoutes?.contains { $0.destinationAddress == "0.0.0.0" && $0.destinationSubnetMask == "0.0.0.0" } == true)
        try check(full.ipv6Settings?.includedRoutes?.contains { $0.destinationAddress == "::" && $0.destinationNetworkPrefixLength == 0 } == true)
        try check(full.dnsSettings?.matchDomains == suffixes)
        let partial = settings(try profile(fields + peer + "192.0.2.53/32, 3fff:1::53/128"))
        try check(partial.ipv4Settings?.includedRoutes?.contains { $0.destinationAddress == "0.0.0.0" && $0.destinationSubnetMask == "0.0.0.0" } == false)
        try check(partial.ipv6Settings?.includedRoutes?.contains { $0.destinationAddress == "::" && $0.destinationNetworkPrefixLength == 0 } == false)
        try check(partial.dnsSettings?.matchDomains == suffixes)
        print("Passed split DNS parser, model, editor, highlighter, UAPI and Apple settings checks")
    }

    static func hasHighlightError(_ field: String) -> Bool {
        guard let spans = highlight_config("[Interface]\n" + field) else { return true }
        defer { free(spans) }
        var cursor = spans
        while cursor.pointee.type != HighlightEnd {
            if cursor.pointee.type == HighlightError { return true }
            cursor += 1
        }
        return false
    }
}
