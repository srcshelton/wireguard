// SPDX-License-Identifier: MIT
import SwiftUI
import UniformTypeIdentifiers

final class ConfigurationEditorDraft: ObservableObject {
    @Published private(set) var model: TunnelViewModel
    @Published var name: String
    private(set) var fieldsEdited = false

    init(_ configuration: TunnelConfiguration) {
        name = configuration.name ?? ""
        model = TunnelViewModel(tunnelConfiguration: configuration)
    }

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
        model = TunnelViewModel(tunnelConfiguration: configuration)
    }

    func validated() -> TunnelViewModel.SaveResult<TunnelConfiguration> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // The source format omits profile names. Allow source editing before the user names a new profile.
        let documentName = trimmed.isEmpty ? tr("newTunnelViewTitle") : trimmed
        if model.interfaceData[.name] != documentName { model.interfaceData[.name] = documentName }
        return model.save()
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
