// SPDX-License-Identifier: MIT

import Foundation

enum ProfileConfigurationReader {
    // Bound both the bytes received and the decoded text. WireGuard keys are parsed by the normal parser.
    static let byteLimit = 1024 * 1024
    static let fileExtensions = ["conf", "txt", "b64"]

    enum ReadError: Error {
        case invalidConfiguration
        case cannotRead
    }

    static func read(from url: URL) throws -> TunnelConfiguration {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<TunnelConfiguration, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            result = Result {
                let fd = open(readable.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { throw ReadError.cannotRead }
                let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? file.close() }
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw ReadError.cannotRead }
                guard info.st_size > 0, info.st_size <= byteLimit else { throw ReadError.invalidConfiguration }
                var data = Data()
                while let block = try file.read(upToCount: 65536), !block.isEmpty {
                    guard block.count <= byteLimit - data.count else { throw ReadError.invalidConfiguration }
                    data.append(block)
                }
                let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
                return try parse(data, name: name, fileExtension: url.pathExtension)
            }
        }
        guard coordinationError == nil, let result else { throw ReadError.cannotRead }
        return try result.get()
    }

    static func parse(_ bytes: Data, name: String, fileExtension: String) throws -> TunnelConfiguration {
        guard !bytes.isEmpty, bytes.count <= byteLimit else { throw ReadError.invalidConfiguration }
        let input = withoutUTF8BOM(bytes)
        let ext = fileExtension.lowercased()
        if ext != "b64", let plain = parseText(input, name: name) { return plain }

        // Standard alphabet and canonical padding. Permit ASCII whitespace for wrapped lines.
        // Foundation's ignoreUnknownCharacters would also accept punctuation and damaged input.
        guard fileExtensions.contains(ext) else { throw ReadError.invalidConfiguration }
        let compact = input.filter { byte in byte != 9 && byte != 10 && byte != 13 && byte != 32 }
        guard !compact.isEmpty, let decoded = Data(base64Encoded: compact),
              decoded.base64EncodedData() == compact,
              let profile = parseText(withoutUTF8BOM(decoded), name: name) else { throw ReadError.invalidConfiguration }
        return profile
    }

    private static func withoutUTF8BOM(_ bytes: Data) -> Data {
        bytes.starts(with: [0xef, 0xbb, 0xbf]) ? bytes.dropFirst(3) : bytes
    }

    private static func parseText(_ bytes: Data, name: String) -> TunnelConfiguration? {
        guard !bytes.contains(0), let source = String(data: bytes, encoding: .utf8) else { return nil }
        return try? TunnelConfiguration(fromWgQuickConfig: source, called: name)
    }
}
