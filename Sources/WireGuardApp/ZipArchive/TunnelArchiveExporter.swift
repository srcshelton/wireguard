// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation
import UniformTypeIdentifiers

enum ArchiveExporterError: WireGuardAppError {
    case noTunnelsToExport

    var alertText: AlertText {
        return (tr("alertNoTunnelsToExportTitle"), tr("alertNoTunnelsToExportMessage"))
    }
}

enum TunnelArchiveExporter {
    static func exportConfigFiles(tunnelConfigurations: [TunnelConfiguration], to url: URL, format: TunnelArchiveFormat, completion: @escaping (WireGuardAppError?) -> Void) {

        guard !tunnelConfigurations.isEmpty else {
            completion(ArchiveExporterError.noTunnelsToExport)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let inputsToArchiver = tunnelConfigurations.map { configuration in
                (fileName: (configuration.name ?? "untitled") + ".conf", contents: Data(configuration.asWgQuickConfig().utf8))
            }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var writeResult: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writable in
                writeResult = Result { try TunnelArchive.archive(inputs: inputsToArchiver, to: writable, format: format) }
            }
            let error: WireGuardAppError?
            if case .failure(let failure) = writeResult {
                error = failure as? WireGuardAppError ?? ZipArchiveError.cantOpenOutputZipFileForWriting
            } else if coordinationError != nil || writeResult == nil {
                error = ZipArchiveError.cantOpenOutputZipFileForWriting
            } else {
                error = nil
            }
            DispatchQueue.main.async { completion(error) }
        }
    }
}

extension TunnelArchiveFormat {
    var displayName: String {
        switch self {
        case .zip: return tr("archiveFormatZIP")
        case .tar: return tr("archiveFormatTAR")
        case .tarGzip: return tr("archiveFormatGzip")
        case .tarBzip2: return tr("archiveFormatBzip2")
        case .tarXZ: return tr("archiveFormatXZ")
        case .tarZstd: return tr("archiveFormatZstd")
        }
    }

    // Each format needs a distinct type for AppKit's native format picker.
    // Short extensions identify compressed tar files without ambiguity.
    var saveType: UTType {
        switch self {
        case .zip: return .zip
        case .tar: return UTType(filenameExtension: "tar")!
        case .tarGzip: return UTType(filenameExtension: "tgz")!
        case .tarBzip2: return UTType(filenameExtension: "tbz2")!
        case .tarXZ: return UTType(filenameExtension: "txz")!
        case .tarZstd: return UTType(filenameExtension: "tzst")!
        }
    }

    static var importTypes: [UTType] {
        // File providers may advertise the outer compression type for .tar.gz etc.
        let extensions = ProfileConfigurationReader.fileExtensions + ["gz", "bz2", "xz", "zst", "tbz"]
        return allCases.map(\.saveType) + extensions.flatMap { UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil) }
    }
}
