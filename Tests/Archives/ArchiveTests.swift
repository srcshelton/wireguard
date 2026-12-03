// SPDX-License-Identifier: MIT
import Foundation

// Only the codec needs to be linked for this interoperability test.
func tr(_ key: String) -> String { key }

@main
enum ArchiveTests {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let inputs: [TunnelArchive.Input] = [
            ("Home.conf", Data("home profile\n".utf8)), ("Café.conf", Data("café profile\n".utf8))
        ]
        func expectRejection(_ label: String = "export", _ operation: () throws -> Void) throws {
            do { try operation() } catch is ZipArchiveError { return }
            throw NSError(domain: "ArchiveTests.ExpectedRejection.\(label)", code: 1)
        }
        for format in TunnelArchiveFormat.allCases {
            let file = root.appendingPathComponent("export." + format.filenameExtension)
            try TunnelArchive.archive(inputs: inputs, to: file, format: format)
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            precondition(attrs[.posixPermissions] as? Int == 0o600)
            let saved = try Data(contentsOf: file)
            for rejected in [[inputs[0], inputs[0]], [("../Home.conf", Data())], [("Big.conf", Data(count: 1048577))]] {
                try expectRejection { try TunnelArchive.archive(inputs: rejected, to: file, format: format) }
                let after = try Data(contentsOf: file)
                precondition(saved == after)
            }
            var sources = [file, root.appendingPathComponent("other." + format.filenameExtension)]
            if format == .zip { sources += ["legacy-utf8.zip", "legacy-cp437.zip"].map { root.appendingPathComponent($0) } }
            for url in sources {
                let restored = try TunnelArchive.unarchive(url: url, requiredFileExtensions: ["conf"])
                precondition(restored.map(\.fileBaseName) == ["Home", "Café"], url.lastPathComponent)
                precondition(restored.map(\.contents) == inputs.map(\.contents), url.lastPathComponent)
            }
        }
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for file in files where file.lastPathComponent.hasPrefix("reject-") {
            try expectRejection(file.lastPathComponent) { _ = try TunnelArchive.unarchive(url: file, requiredFileExtensions: ["conf"]) }
        }
        for alias in ["TGZ", "tbz", "tbz2", "txz", "tzst", "gz", "xz", "bz2", "zst"] {
            let url = root.appendingPathComponent("renamed." + alias)
            guard let format = TunnelArchiveFormat.matching(url) else { preconditionFailure(alias) }
            try FileManager.default.copyItem(at: root.appendingPathComponent("export." + format.filenameExtension), to: url)
            let result = try TunnelArchive.unarchive(url: url, requiredFileExtensions: ["CONF"])
            precondition(result.count == 2)
        }
        print("All six archive formats and aliases passed native validation.")
    }
}
