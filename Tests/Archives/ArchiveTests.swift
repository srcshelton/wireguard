// SPDX-License-Identifier: MIT
import Foundation
import UniformTypeIdentifiers

// The codec and profile reader can run independently of the application.
func tr(_ key: String) -> String { key }
// The production manager supplies the display ordering; no VPN operations are needed here.
enum TunnelsManager {
    static func tunnelNameIsLessThan(_ lhs: String, _ rhs: String) -> Bool { lhs < rhs }
}

@main
enum ArchiveTests {
    static func main() throws {
        let b64Types = UTType.types(tag: "b64", tagClass: .filenameExtension, conformingTo: nil)
        precondition(!b64Types.isEmpty && b64Types.allSatisfy(TunnelArchiveFormat.importTypes.contains))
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
                let restored = try TunnelArchive.unarchive(url: url, requiredFileExtensions: ["conf"], transformMember: { $0 })
                precondition(restored.map(\.fileBaseName) == ["Home", "Café"], url.lastPathComponent)
                precondition(restored.map(\.contents) == inputs.map(\.contents), url.lastPathComponent)
            }
        }
        try verifyProfileImports(in: root)
        precondition(mkfifo(root.appendingPathComponent("reject-fifo.tar").path, 0o600) == 0)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for file in files where file.lastPathComponent.hasPrefix("reject-") {
            try expectRejection(file.lastPathComponent) { _ = try TunnelArchive.unarchive(url: file, requiredFileExtensions: ["conf"], transformMember: { $0 }) }
        }
        for alias in ["TGZ", "tbz", "tbz2", "txz", "tzst", "gz", "xz", "bz2", "zst"] {
            let url = root.appendingPathComponent("renamed." + alias)
            guard let format = TunnelArchiveFormat.matching(url) else { preconditionFailure(alias) }
            try FileManager.default.copyItem(at: root.appendingPathComponent("export." + format.filenameExtension), to: url)
            let result = try TunnelArchive.unarchive(url: url, requiredFileExtensions: ["CONF"], transformMember: { $0 })
            precondition(result.count == 2)
        }
        print("All six archive formats and aliases passed native validation.")
    }

    static func verifyProfileImports(in root: URL) throws {
        let key = PrivateKey()
        let plain = Data("# Example\r\n[Interface]\r\nPrivateKey = \(key.base64Key)\r\n".utf8)
        let bom = Data([0xef, 0xbb, 0xbf]) + plain
        let wrapped = Data(bom.base64EncodedString(options: [.lineLength64Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]).utf8)
        for data in [plain, bom, wrapped, Data([0xef, 0xbb, 0xbf]) + wrapped] {
            let profile = try ProfileConfigurationReader.parse(data, name: "Imported", fileExtension: "conf")
            precondition(profile.interface.privateKey == key && profile.name == "Imported")
        }
        var invalid = [Data(key.base64Key.utf8), Data("ordinary readme".utf8), Data("foo=bar\n".utf8) + plain,
                       wrapped.base64EncodedData(), wrapped + Data("!".utf8), Data([0xff, 0xfe, 0xff]).base64EncodedData(),
                       Data("prefix\0".utf8) + plain, Data(repeating: 32, count: ProfileConfigurationReader.byteLimit + 1)]
        invalid.append(Data("data:text/plain;base64,".utf8) + wrapped)
        invalid.append((plain + Data("[Peer]\n".utf8)).base64EncodedData())
        for bytes in invalid {
            do {
                _ = try ProfileConfigurationReader.parse(bytes, name: "Bad", fileExtension: "conf")
                preconditionFailure("Unexpected profile")
            } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
        }

        let encodedProfile = try ProfileConfigurationReader.parse(wrapped, name: "Office", fileExtension: "B64")
        precondition(encodedProfile.interface.privateKey == key)
        for bytes in [plain, wrapped.base64EncodedData(), Data(key.base64Key.utf8)] {
            do {
                _ = try ProfileConfigurationReader.parse(bytes, name: "Bad", fileExtension: "b64")
                preconditionFailure("Accepted non-profile encoding")
            } catch ProfileConfigurationReader.ReadError.invalidConfiguration {}
        }

        for format in TunnelArchiveFormat.allCases {
            let url = root.appendingPathComponent("profiles." + format.filenameExtension)
            try TunnelArchive.archive(inputs: [
                ("Main.conf", plain), ("MAIN.txt", Data("Documentation".utf8)), ("ReadMe.txt", Data("Notes".utf8)),
                ("Loose.TXT", bom), ("Wrapped.conf", wrapped), ("Encoded.txt", wrapped),
                ("Office.HQ.B64", wrapped), ("Unencoded.b64", plain), ("Bad.conf", Data("invalid".utf8))
            ], to: url, format: format)
            let profiles = try TunnelArchiveImporter.configurations(in: url)
            precondition(profiles.count == 7 && profiles.compactMap { $0 }.count == 5)
            precondition(Set(profiles.compactMap { $0?.name }) == ["Main", "Loose", "Wrapped", "Encoded", "Office.HQ"])
            precondition(profiles.compactMap { $0 }.allSatisfy { $0.interface.privateKey == key })
            for ext in ["txt", "B64"] {
                try TunnelArchive.archive(inputs: [("Main.conf", plain), ("MAIN." + ext, wrapped)], to: url, format: format)
                do {
                    _ = try TunnelArchiveImporter.configurations(in: url)
                    preconditionFailure("Accepted two valid profiles with the same name")
                } catch ZipArchiveError.badArchive {}
            }
        }
    }

}
