// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation

enum TunnelArchiveImporter {
    // Bound peak decompression memory when the file panel returns several archives.
    private static let queue = DispatchQueue(label: "WireGuard.archive-import", qos: .userInitiated)

    static func importConfigFiles(from url: URL, completion: @escaping (Result<[TunnelConfiguration?], ZipArchiveError>) -> Void) {
        queue.async {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var read: Result<[TunnelConfiguration?], Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
                read = Result { try configurations(in: readable) }
            }
            let result: Result<[TunnelConfiguration?], ZipArchiveError>
            if coordinationError == nil, let read {
                result = read.mapError { $0 as? ZipArchiveError ?? .badArchive }
            } else {
                result = .failure(.cantOpenInputZipFile)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    static func configurations(in url: URL) throws -> [TunnelConfiguration?] {
        let members: [(name: String, config: TunnelConfiguration?)] = try TunnelArchive.unarchive(
            url: url, requiredFileExtensions: ProfileConfigurationReader.fileExtensions
        ) { member in
            let config = try? ProfileConfigurationReader.parse(member.contents, name: member.fileBaseName, fileExtension: member.fileExtension)
            // Text files are optional candidates. Ignore unrelated documentation before checking profile name collisions.
            if member.fileExtension == "txt" && config == nil { return nil }
            return (member.fileBaseName, config)
        }
        guard !members.isEmpty else { throw ZipArchiveError.noTunnelsInZipArchive }
        return members.sorted { TunnelsManager.tunnelNameIsLessThan($0.name, $1.name) }.map(\.config)
    }
}
