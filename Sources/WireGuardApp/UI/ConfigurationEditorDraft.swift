// SPDX-License-Identifier: MIT
import SwiftUI
import UniformTypeIdentifiers

final class ConfigurationEditorDraft: ObservableObject {
    @Published private(set) var model: TunnelViewModel
    private(set) var peerRows: [TunnelViewModel.PeerData]
    private var addedPeers = Set<ObjectIdentifier>()
    let originalOnDemand: ActivateOnDemandOption
    @Published var onDemand: ProfileOnDemandDraft
    @Published var name: String
    private var serverText: String
    private var searchText: String
    private(set) var fieldsEdited = false

    init(_ configuration: TunnelConfiguration?, onDemand option: ActivateOnDemandOption = .off) {
        originalOnDemand = option
        onDemand = ProfileOnDemandDraft(option)
        name = configuration?.name ?? ""
        serverText = configuration?.interface.dns.map(\.stringRepresentation).joined(separator: ", ") ?? ""
        searchText = configuration?.interface.dnsSearch.joined(separator: ", ") ?? ""
        let loaded = TunnelViewModel(tunnelConfiguration: configuration)
        peerRows = loaded.peersData
        model = loaded
    }

    var routingPeer: TunnelViewModel.PeerData? {
        guard let peer = model.peersData.first, peer.shouldAllowExcludePrivateIPsControl else { return nil }
        return peer
    }

    func setPrivateRangeExclusion(_ enabled: Bool) {
        guard let peer = routingPeer, peer.excludePrivateIPsValue != enabled else { return }
        changed()
        peer.excludePrivateIPsValueChanged(isOn: enabled, dnsServers: serverText, oldDNSServers: serverText)
    }

    func markListStructureEdited() { fieldsEdited = true }

    private func changed() {
        fieldsEdited = true
        objectWillChange.send()
    }

    func field(_ key: TunnelViewModel.InterfaceField) -> Binding<String> {
        Binding(get: { self.model.interfaceData[key] }, set: { value in
            self.changed()
            if key == .dns {
                _ = self.model.updateDNSServersInAllowedIPsIfRequired(oldDNSServers: self.model.interfaceData[.dns], newDNSServers: value)
            }
            self.model.interfaceData[key] = value
        })
    }

    func dnsList(servers: Bool) -> Binding<String> {
        Binding(get: { servers ? self.serverText : self.searchText }, set: { value in
            if servers { self.serverText = value } else { self.searchText = value }
            let combined = [self.serverText, self.searchText].filter { !$0.isEmpty }.joined(separator: ", ")
            self.field(.dns).wrappedValue = combined
        })
    }

    func field(_ key: TunnelViewModel.PeerField, of peer: TunnelViewModel.PeerData) -> Binding<String> {
        Binding(get: { peer[key] }, set: { value in
            self.changed()
            peer[key] = value
            if self.addedPeers.contains(ObjectIdentifier(peer)) {
                self.synchronizePeers()
            }
        })
    }

    func addPeer() -> TunnelViewModel.PeerData {
        if let blank = peerRows.first(where: isBlankPeer) { return blank }
        changed()
        let peer = TunnelViewModel.PeerData(index: peerRows.count)
        addedPeers.insert(ObjectIdentifier(peer))
        peerRows.append(peer)
        return peer
    }

    // Untouched optional rows do not participate in validation or affect single-peer routing.
    func isBlankPeer(_ peer: TunnelViewModel.PeerData) -> Bool {
        addedPeers.contains(ObjectIdentifier(peer)) && peer.scratchpad.isEmpty
    }

    private func synchronizePeers() {
        let populated = peerRows.filter { !isBlankPeer($0) }
        if !populated.elementsEqual(model.peersData, by: { $0 === $1 }) {
            model.setPeers(populated)
        }
    }

    func remove(_ peer: TunnelViewModel.PeerData) {
        guard peerRows.contains(where: { $0 === peer }) else { return }
        changed()
        peerRows.removeAll { $0 === peer }
        addedPeers.remove(ObjectIdentifier(peer))
        synchronizePeers()
    }

    func replace(with configuration: TunnelConfiguration) {
        changed()
        addedPeers.removeAll()
        name = configuration.name ?? ""
        serverText = configuration.interface.dns.map(\.stringRepresentation).joined(separator: ", ")
        searchText = configuration.interface.dnsSearch.joined(separator: ", ")
        let loaded = TunnelViewModel(tunnelConfiguration: configuration)
        peerRows = loaded.peersData
        model = loaded
    }

    func validated() -> TunnelViewModel.SaveResult<TunnelConfiguration> {
        let servers = serverText.splitToArray(trimmingCharacters: .whitespacesAndNewlines)
        let searches = searchText.splitToArray(trimmingCharacters: .whitespacesAndNewlines)
        guard servers.allSatisfy({ !$0.utf8.contains(0) && DNSServer(from: $0) != nil }) else {
            return .error(tr("editorInvalidServerRow"))
        }
        guard searches.allSatisfy({ !$0.utf8.contains(0) && DNSServer(from: $0) == nil }) else {
            return .error(tr("editorInvalidSearchRow"))
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // The source format omits profile names. Allow source editing before the user names a new profile.
        let documentName = trimmed.isEmpty ? tr("newTunnelViewTitle") : trimmed
        if model.interfaceData[.name] != documentName { model.interfaceData[.name] = documentName }
        return model.save()
    }
}

struct ProfileOnDemandDraft {
    struct NetworkName: Identifiable {
        let id = UUID()
        var name: String
    }

    private let initial: ActivateOnDemandOption
    var nonWiFi: Bool
    var wifi: Bool
    var rule: ActivateOnDemandViewModel.OnDemandSSIDOption
    var networks: [NetworkName]

    init(_ option: ActivateOnDemandOption) {
        initial = option
        let model = ActivateOnDemandViewModel(option: option)
        nonWiFi = model.isNonWiFiInterfaceEnabled
        wifi = model.isWiFiInterfaceEnabled
        rule = model.ssidOption
        let names = model.selectedSSIDs.filter { !$0.isEmpty }
        networks = (names.isEmpty ? [""] : names).map { NetworkName(name: $0) }
    }

    var needsNetwork: Bool { wifi && rule != .anySSID && !networks.contains { !$0.name.isEmpty } }

    var option: ActivateOnDemandOption {
        let names = networks.map(\.name).filter { !$0.isEmpty }
        let model = ActivateOnDemandViewModel(option: initial)
        if model.isNonWiFiInterfaceEnabled == nonWiFi, model.isWiFiInterfaceEnabled == wifi,
           model.ssidOption == rule, model.selectedSSIDs.filter({ !$0.isEmpty }) == names { return initial }
        model.isNonWiFiInterfaceEnabled = nonWiFi
        model.isWiFiInterfaceEnabled = wifi
        model.ssidOption = rule
        model.selectedSSIDs = names
        return model.toOnDemandOption()
    }

    mutating func addNetwork() -> UUID {
        if let blank = networks.first(where: { $0.name.isEmpty }) { return blank.id }
        let network = NetworkName(name: "")
        networks.append(network)
        return network.id
    }

    mutating func updateNetwork(_ id: UUID, to name: String) {
        guard let index = networks.firstIndex(where: { $0.id == id }) else { return }
        networks[index].name = name
        if name.isEmpty { networks.removeAll { $0.id != id && $0.name.isEmpty } }
    }
}

struct ConfigurationListRows {
    struct Entry: Identifiable {
        let id = UUID()
        var text: String
    }

    private(set) var entries: [Entry]

    init(_ text: String) {
        let items = text.splitToArray(trimmingCharacters: .whitespacesAndNewlines)
        entries = (items.isEmpty ? [""] : items).map { Entry(text: $0) }
    }

    var value: String {
        entries.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    mutating func append() -> UUID {
        if let blank = entries.first(where: { $0.text.isEmpty }) { return blank.id }
        let row = Entry(text: "")
        entries.append(row)
        return row.id
    }

    mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    mutating func edit(_ id: UUID, text: String) -> UUID? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        // Whitespace and commas separate network entries. A deliberately typed
        // delimiter advances to one blank row; pasted runs never create extra rows.
        let separators: (Character) -> Bool = { $0 == "," || $0.isWhitespace }
        let old = entries[index].text
        let parts = text.split(whereSeparator: separators)
        guard let first = parts.first else {
            entries[index].text = ""
            entries.removeAll { $0.id != id && $0.text.isEmpty }
            return nil
        }
        entries[index].text = String(first)
        if !old.isEmpty, parts.count == 1, let last = text.last, separators(last), text.dropLast() == old {
            let next = Entry(text: "")
            entries.insert(next, at: index + 1)
            entries.removeAll { $0.id != next.id && $0.text.isEmpty }
            return next.id
        }
        let inserted = parts.dropFirst().map { Entry(text: String($0)) }
        entries.insert(contentsOf: inserted, at: index + 1)
        return inserted.last?.id
    }

    mutating func synchronize(_ external: String) {
        guard external != value else { return }
        var previous = entries
        let items = external.splitToArray(trimmingCharacters: .whitespacesAndNewlines)
        entries = items.map { text in
            if let index = previous.firstIndex(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == text }) {
                return previous.remove(at: index)
            }
            return Entry(text: text)
        }
    }
}

struct ConfigurationArchiveChoices: Identifiable {
    let id = UUID()
    let profiles: [TunnelConfiguration]
    let skipped: Int

    init(_ contents: [TunnelConfiguration?]) {
        profiles = contents.compactMap { $0 }
        skipped = contents.count - profiles.count
    }

    static func notice(skipped: Int) -> String? {
        guard skipped > 0 else { return nil }
        return skipped == 1 ? tr("editorArchiveSkippedOne") : tr(format: "editorArchiveSkippedMany", skipped)
    }
}

struct ProfileConfigurationFile: FileDocument {
    static let contentType = UTType(filenameExtension: "conf") ?? .plainText
    static var readableContentTypes: [UTType] { [contentType] }
    let contents: Data

    init(_ configuration: TunnelConfiguration) {
        contents = Data(configuration.asWgQuickConfig().utf8)
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        contents = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { privateFile }

    var privateFile: FileWrapper {
        let file = FileWrapper(regularFileWithContents: contents)
        file.fileAttributes = [
            FileAttributeKey.type.rawValue: FileAttributeType.typeRegular.rawValue,
            FileAttributeKey.posixPermissions.rawValue: 0o600
        ]
        #if os(iOS)
        file.fileAttributes[FileAttributeKey.protectionKey.rawValue] = FileProtectionType.complete.rawValue
        #endif
        return file
    }

    static func read(from url: URL) throws -> TunnelConfiguration {
        try ProfileConfigurationReader.read(from: url)
    }

    static func suggestedName(for name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let safe = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return safe.isEmpty ? "WireGuard" : safe
    }
}
