// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation

enum ZipArchiveError: WireGuardAppError {
    case cantOpenInputZipFile
    case cantOpenOutputZipFileForWriting
    case badArchive
    case noTunnelsInZipArchive

    var alertText: AlertText {
        switch self {
        case .cantOpenInputZipFile:
            return (tr("archiveReadTitle"), tr("archiveReadMessage"))
        case .cantOpenOutputZipFileForWriting:
            return (tr("archiveWriteTitle"), tr("archiveWriteMessage"))
        case .badArchive:
            return (tr("archiveReadTitle"), tr("archiveInvalidMessage"))
        case .noTunnelsInZipArchive:
            return (tr("archiveEmptyTitle"), tr("archiveEmptyMessage"))
        }
    }
}

enum TunnelArchiveFormat: String, CaseIterable {
    case zip, tar, tarGzip, tarBzip2, tarXZ, tarZstd

    var filenameExtension: String {
        switch self {
        case .zip: return "zip"
        case .tar: return "tar"
        case .tarGzip: return "tar.gz"
        case .tarBzip2: return "tar.bz2"
        case .tarXZ: return "tar.xz"
        case .tarZstd: return "tar.zst"
        }
    }

    static func matching(_ url: URL) -> Self? {
        switch url.pathExtension.lowercased() {
        case "zip": return .zip
        case "tar": return .tar
        case "gz", "tgz": return .tarGzip
        case "bz2", "tbz2", "tbz": return .tarBzip2
        case "xz", "txz": return .tarXZ
        case "zst", "tzst": return .tarZstd
        default: return nil
        }
    }

    fileprivate var codec: wg_archive_codec? {
        switch self {
        case .zip, .tar: return nil
        case .tarGzip: return WG_GZIP
        case .tarBzip2: return WG_BZIP2
        case .tarXZ: return WG_XZ
        case .tarZstd: return WG_ZSTD
        }
    }
}

enum TunnelArchive {
    typealias Input = (fileName: String, contents: Data)
    struct Entry {
        let fileBaseName: String
        let fileExtension: String
        let contents: Data
    }

    private static let maxEntries = 1024
    private static let maxFile = ProfileConfigurationReader.byteLimit
    private static let maxPayload = 16 * 1024 * 1024
    private static let maxArchive = 32 * 1024 * 1024

    static func archive(inputs: [Input], to destination: URL, format: TunnelArchiveFormat) throws {
        var names = Set<String>()
        var total = 0
        guard !inputs.isEmpty, inputs.count <= maxEntries else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
        for (name, data) in inputs {
            guard !name.isEmpty, name.utf8.count <= 255, name != ".", name != "..",
                  !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
                  names.insert(name.lowercased()).inserted, data.count <= maxFile,
                  data.count <= maxPayload - total else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
            total += data.count
        }
        let fm = FileManager.default
        let directory = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: directory) }
        let staged = directory.appendingPathComponent(UUID().uuidString)
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        guard fm.createFile(atPath: staged.path, contents: nil, attributes: attributes) else {
            throw ZipArchiveError.cantOpenOutputZipFileForWriting
        }
        if format == .zip {
            try writeZip(inputs, to: staged)
        } else {
            let tar = try writeTar(inputs, capacity: total + inputs.count * 4096 + 10240)
            let encoded = try transform(tar, codec: format.codec, compress: true)
            let handle = try FileHandle(forWritingTo: staged)
            do {
                try handle.write(contentsOf: encoded)
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }
        }
        guard rename(staged.path, destination.path) == 0 else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
    }

    static func unarchive<Value>(url: URL, requiredFileExtensions: [String],
                                 transformMember: (Entry) throws -> Value?) throws -> [Value] {
        guard let format = TunnelArchiveFormat.matching(url) else { throw ZipArchiveError.badArchive }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ZipArchiveError.cantOpenInputZipFile }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= maxArchive else { throw ZipArchiveError.badArchive }
        var collector = Collector(extensions: Set(requiredFileExtensions.map { $0.lowercased() }))
        if format == .zip {
            // Open the exact vetted file, even if a provider replaces the name.
            try readZip(fd: handle.fileDescriptor, into: &collector)
        } else {
            var input = Data()
            while let block = try handle.read(upToCount: 65536), !block.isEmpty {
                guard block.count <= maxArchive - input.count else { throw ZipArchiveError.badArchive }
                input.append(block)
            }
            let tar = try transform(input, codec: format.codec, compress: false)
            try readTar(tar, into: &collector)
        }
        var names = Set<String>()
        return try collector.entries.compactMap { member in
            guard let value = try transformMember(member) else { return nil }
            guard names.insert(member.fileBaseName.lowercased()).inserted else { throw ZipArchiveError.badArchive }
            return value
        }
    }

    private struct Collector {
        let extensions: Set<String>
        var entries = [Entry]()
        var count = 0
        var total = 0

        mutating func accept(path: String, size: Int, directory: Bool) throws -> (String, String)? {
            count += 1
            let components = path.split(separator: "/")
            guard count <= maxEntries, size >= 0, size <= maxPayload - total, (!directory || size == 0),
                  !path.isEmpty, path.utf8.count <= 4096, !path.hasPrefix("/"),
                  !path.contains("\\"), !path.contains("\0"), !components.contains(".."),
                  !((components.first ?? "").hasSuffix(":")) else { throw ZipArchiveError.badArchive }
            total += size
            guard !directory, let leaf = components.last, !leaf.isEmpty, leaf != ".",
                  !components.contains("__MACOSX"), !leaf.hasPrefix("._") else { return nil }
            let fileName = String(leaf) as NSString
            let ext = fileName.pathExtension.lowercased()
            guard extensions.contains(ext) else { return nil }
            // Large unrelated text documents are not profile candidates. Their bytes still count toward maxPayload.
            if ext == "txt" && size > maxFile { return nil }
            let base = fileName.deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
            guard size <= maxFile, !base.isEmpty else { throw ZipArchiveError.badArchive }
            return (base, ext)
        }
    }

    private static func transform(_ input: Data, codec: wg_archive_codec?, compress: Bool) throws -> Data {
        guard let codec else { return input }
        var output: UnsafeMutablePointer<UInt8>?
        var size = 0
        let ok = input.withUnsafeBytes {
            wg_archive_transform(codec, compress, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, maxArchive, &output, &size)
        }
        guard ok, let output else { throw compress ? ZipArchiveError.cantOpenOutputZipFileForWriting : .badArchive }
        return Data(bytesNoCopy: output, count: size, deallocator: .free)
    }

    private static func writeTar(_ inputs: [Input], capacity: Int) throws -> Data {
        let failure = ZipArchiveError.cantOpenOutputZipFileForWriting
        guard let archive = archive_write_new() else { throw failure }
        defer { archive_write_free(archive) }
        var buffer = Data(count: capacity)
        var length = 0
        try buffer.withUnsafeMutableBytes { raw in
            guard archive_write_set_format_pax_restricted(archive) == ARCHIVE_OK,
                  archive_write_set_bytes_per_block(archive, 0) == ARCHIVE_OK,
                  archive_write_open_memory(archive, raw.baseAddress, raw.count, &length) == ARCHIVE_OK else { throw failure }
            // All writer operations (including close on failure) must finish while the buffer is pinned.
            var closed = false
            defer { if !closed { archive_write_close(archive) } }
            for (name, data) in inputs {
                guard let entry = archive_entry_new() else { throw failure }
                defer { archive_entry_free(entry) }
                archive_entry_set_pathname(entry, name)
                archive_entry_set_mode(entry, S_IFREG | 0o600)
                archive_entry_set_size(entry, Int64(data.count))
                guard archive_write_header(archive, entry) == ARCHIVE_OK,
                      data.withUnsafeBytes({ archive_write_data(archive, $0.baseAddress, $0.count) }) == data.count,
                      archive_write_finish_entry(archive) == ARCHIVE_OK else { throw failure }
            }
            let result = archive_write_close(archive)
            closed = true
            guard result == ARCHIVE_OK else { throw failure }
        }
        buffer.count = length
        return buffer
    }

    private static func readTar(_ tar: Data, into collector: inout Collector) throws {
        guard tar.count >= 1024, tar.count.isMultiple(of: 512), tar.suffix(1024).allSatisfy({ $0 == 0 }),
              let archive = archive_read_new() else { throw ZipArchiveError.badArchive }
        try tar.withUnsafeBytes { raw in
            defer { archive_read_free(archive) }
            guard archive_read_support_format_tar(archive) == ARCHIVE_OK,
                  archive_read_open_memory(archive, raw.baseAddress, raw.count) == ARCHIVE_OK else { throw ZipArchiveError.badArchive }
            while true {
                var entry: OpaquePointer?
                let result = archive_read_next_header(archive, &entry)
                if result == ARCHIVE_EOF {
                    // libarchive stops at the first tar terminator. Require two zero blocks and
                    // zero padding through EOF so a second archive cannot disappear silently.
                    guard let end = Int(exactly: archive_read_header_position(archive)),
                          end >= 0, end <= tar.count - 1024, tar[end...].allSatisfy({ $0 == 0 }) else {
                        throw ZipArchiveError.badArchive
                    }
                    break
                }
                guard result == ARCHIVE_OK, let entry,
                      archive_entry_symlink(entry) == nil, archive_entry_hardlink(entry) == nil,
                      archive_entry_sparse_count(entry) == 0,
                      let path = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                      let name = String(validatingUTF8: path),
                      let size = Int(exactly: archive_entry_size(entry)) else { throw ZipArchiveError.badArchive }
                let kind = archive_entry_filetype(entry)
                guard kind == S_IFREG || kind == S_IFDIR else { throw ZipArchiveError.badArchive }
                if let base = try collector.accept(path: name, size: size, directory: kind == S_IFDIR) {
                    var data = Data(count: size)
                    let read = data.withUnsafeMutableBytes { archive_read_data(archive, $0.baseAddress, $0.count) }
                    guard read == size else { throw ZipArchiveError.badArchive }
                    collector.entries.append(Entry(fileBaseName: base.0, fileExtension: base.1, contents: data))
                }
            }
        }
    }

    private static func writeZip(_ inputs: [Input], to url: URL) throws {
        guard let archive = zipOpen(url.path, APPEND_STATUS_CREATE) else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
        var closed = false
        defer { if !closed { zipClose(archive, nil) } }
        var info = zip_fileinfo()
        info.external_fa = UInt(S_IFREG | 0o600) << 16
        info.tmz_date.tm_year = 1980
        info.tmz_date.tm_mday = 1
        for (name, data) in inputs {
            // Unix creator and UTF-8 name flag let independent readers preserve mode and non-ASCII names.
            guard zipOpenNewFileInZip4_64(archive, name, &info, nil, 0, nil, 0, nil, Z_DEFLATED, Z_DEFAULT_COMPRESSION,
                                         0, -MAX_WBITS, DEF_MEM_LEVEL, Z_DEFAULT_STRATEGY, nil, 0,
                                         3 << 8 | 20, 1 << 11, 0) == ZIP_OK else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
            let result = data.withUnsafeBytes { zipWriteInFileInZip(archive, $0.baseAddress, UInt32($0.count)) }
            let finish = zipCloseFileInZip(archive)
            guard result == ZIP_OK, finish == ZIP_OK else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
        }
        let result = zipClose(archive, nil)
        closed = true
        guard result == ZIP_OK else { throw ZipArchiveError.cantOpenOutputZipFileForWriting }
    }

    private static func zipName(_ bytes: [CChar], length: Int, utf8: Bool) -> String? {
        // Upstream minizip wrote UTF-8 without setting bit 11. Older PC tools used CP437.
        if let name = String(validatingUTF8: bytes) { return name }
        guard !utf8 else { return nil }
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
        return bytes.withUnsafeBytes { String(data: Data($0.prefix(length)), encoding: String.Encoding(rawValue: encoding)) }
    }

    private static func readZip(fd: Int32, into collector: inout Collector) throws {
        guard let archive = wg_unzip_open_fd(fd) else { throw ZipArchiveError.badArchive }
        defer { unzClose(archive) }
        var global = unz_global_info64()
        guard unzGetGlobalInfo64(archive, &global) == UNZ_OK, global.number_entry <= maxEntries else { throw ZipArchiveError.badArchive }
        if global.number_entry == 0 { return }
        var status = unzGoToFirstFile(archive)
        var path = [CChar](repeating: 0, count: 4097)
        var buffer = [UInt8](repeating: 0, count: 16384)
        while status == UNZ_OK {
            var info = unz_file_info64()
            guard unzGetCurrentFileInfo64(archive, &info, &path, UInt(path.count), nil, 0, nil, 0) == UNZ_OK,
                  info.size_filename > 0, info.size_filename < path.count, strlen(path) == info.size_filename,
                  let name = zipName(path, length: Int(info.size_filename), utf8: info.flag & (1 << 11) != 0),
                  let size = Int(exactly: info.uncompressed_size),
                  info.flag & 1 == 0 else { throw ZipArchiveError.badArchive }
            let kind = mode_t((info.external_fa >> 16) & UInt(S_IFMT))
            guard kind == 0 || kind == S_IFDIR || kind == S_IFREG else { throw ZipArchiveError.badArchive }
            let base = try collector.accept(path: name, size: size, directory: name.hasSuffix("/") || kind == S_IFDIR)
            guard unzOpenCurrentFile(archive) == UNZ_OK else { throw ZipArchiveError.badArchive }
            var data = Data()
            var consumed = 0
            while true {
                let n = unzReadCurrentFile(archive, &buffer, UInt32(buffer.count))
                if n == 0 { break }
                guard n > 0, n <= size - consumed else { throw ZipArchiveError.badArchive }
                consumed += Int(n)
                if base != nil { data.append(buffer, count: Int(n)) }
            }
            guard unzCloseCurrentFile(archive) == UNZ_OK, consumed == size else { throw ZipArchiveError.badArchive }
            if let base { collector.entries.append(Entry(fileBaseName: base.0, fileExtension: base.1, contents: data)) }
            status = unzGoToNextFile(archive)
        }
        guard status == UNZ_END_OF_LIST_OF_FILE, collector.count == global.number_entry else { throw ZipArchiveError.badArchive }
    }
}
