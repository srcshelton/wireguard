// SPDX-License-Identifier: MIT
import SwiftUI
import UniformTypeIdentifiers

final class ConfigurationEditorDraft: ObservableObject {
    @Published private(set) var model: TunnelViewModel
    @Published var name: String
    private var serverText: String
    private var searchText: String
    private(set) var fieldsEdited = false

    init(_ configuration: TunnelConfiguration) {
        name = configuration.name ?? ""
        serverText = configuration.interface.dns.map(\.stringRepresentation).joined(separator: ", ")
        searchText = configuration.interface.dnsSearch.joined(separator: ", ")
        model = TunnelViewModel(tunnelConfiguration: configuration)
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
        Binding(get: { peer[key] }, set: { value in self.changed(); peer[key] = value })
    }

    func addPeer() -> TunnelViewModel.PeerData {
        changed()
        model.appendEmptyPeer()
        return model.peersData[model.peersData.count - 1]
    }

    func remove(_ peer: TunnelViewModel.PeerData) {
        guard model.peersData.contains(where: { $0 === peer }) else { return }
        changed()
        model.deletePeer(peer: peer)
    }

    func replace(with configuration: TunnelConfiguration) {
        changed()
        name = configuration.name ?? ""
        serverText = configuration.interface.dns.map(\.stringRepresentation).joined(separator: ", ")
        searchText = configuration.interface.dnsSearch.joined(separator: ", ")
        model = TunnelViewModel(tunnelConfiguration: configuration)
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
        guard text.contains(where: separators) else {
            entries[index].text = text
            return nil
        }
        let old = entries[index].text
        let parts = text.split(whereSeparator: separators)
        entries[index].text = parts.first.map(String.init) ?? ""
        var inserted = parts.dropFirst().map { Entry(text: String($0)) }
        if !old.isEmpty, parts.count == 1, let last = text.last, separators(last), text.dropLast() == old {
            inserted.append(Entry(text: ""))
        }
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
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<TunnelConfiguration, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { readable in
            result = Result {
                let name = url.deletingPathExtension().lastPathComponent
                let source = try String(contentsOf: readable, encoding: .utf8)
                return try TunnelConfiguration(fromWgQuickConfig: source, called: name)
            }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    static func suggestedName(for name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let safe = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return safe.isEmpty ? "WireGuard" : safe
    }
}
