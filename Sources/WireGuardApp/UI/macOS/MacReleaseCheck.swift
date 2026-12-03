// SPDX-License-Identifier: MIT

import Foundation

struct MacReleaseCheck {
    static let repository = "srcshelton/wireguard"
    static let releasePage = URL(string: "https://github.com/srcshelton/wireguard/releases")!

    struct Version: Comparable {
        let tag: String
        private let numbers: [Int]

        init?(_ tag: String) {
            // Match upstream's marketing-version/build tag convention, e.g. 1.0.16-27.
            let pieces = tag.split(separator: "-", omittingEmptySubsequences: false)
            guard pieces.count == 2 else { return nil }
            let fields = pieces[0].split(separator: ".", omittingEmptySubsequences: false) + [pieces[1]]
            guard fields.count == 4, fields.allSatisfy({ field in
                (1...9).contains(field.count) && field.utf8.allSatisfy { (48...57).contains($0) }
                    && (field.count == 1 || field.first != "0")
            }) else { return nil }
            numbers = fields.compactMap { Int($0) }
            self.tag = tag
        }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
    }

    struct Release {
        let version: Version
        let commit: String

        var page: URL { MacReleaseCheck.releasePage.appendingPathComponent("tag").appendingPathComponent(version.tag) }
    }

    enum Comparison {
        case latestSource, newerRelease, newerLocalVersion, differentSource, unverifiedSource
    }

    struct GitHubError: Error {
        let status: Int
    }

    enum InvalidResponse: Error { case release, commit }

    private struct Metadata: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
    }

    static func compare(_ release: Release, installed: Version?, commit: String?, modified: String?) -> Comparison {
        guard let installed else { return .unverifiedSource }
        if installed < release.version { return .newerRelease }
        if installed > release.version { return .newerLocalVersion }
        guard modified == "NO", let commit, isCommit(commit) else { return .unverifiedSource }
        return commit == release.commit ? .latestSource : .differentSource
    }

    private static func isCommit(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    typealias Load = (URLRequest) async throws -> (Data, URLResponse)

    static func fetchLatest() async throws -> Release? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return try await latest { request in
            let (bytes, response) = try await session.bytes(for: request)
            let limit = 2_000_000
            guard response.expectedContentLength <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return (data, response)
        }
    }

    static func latest(load: Load) async throws -> Release? {
        func get(_ path: String, mime: String = "application/vnd.github+json") async throws -> (Data, Int) {
            let url = URL(string: "https://api.github.com/repos/\(repository)/\(path)")!
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue(mime, forHTTPHeaderField: "Accept")
            request.setValue("WireGuard-Apple-Fork-Update-Check", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await load(request)
            guard let http = response as? HTTPURLResponse, http.url == url else { throw InvalidResponse.release }
            return (data, http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let (data, status) = try await get("releases/latest")
        if status == 404 {
            // GitHub also uses 404 for an inaccessible repository. Confirm the public releases collection exists.
            let (list, listStatus) = try await get("releases?per_page=1")
            guard listStatus == 200 else { throw GitHubError(status: listStatus) }
            let entries = try decoder.decode([Metadata].self, from: list)
            guard entries.allSatisfy({ $0.prerelease || $0.draft }) else { throw InvalidResponse.release }
            return nil
        }
        guard status == 200 else { throw GitHubError(status: status) }
        let metadata = try decoder.decode(Metadata.self, from: data)
        guard !metadata.prerelease, !metadata.draft, let version = Version(metadata.tagName) else {
            throw InvalidResponse.release
        }
        // target_commitish may be a branch name. Resolve the published tag to its full commit.
        let (sha, commitStatus) = try await get("commits/\(version.tag)", mime: "application/vnd.github.sha")
        guard commitStatus == 200 else { throw GitHubError(status: commitStatus) }
        guard let commit = String(data: sha, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              isCommit(commit) else { throw InvalidResponse.commit }
        return Release(version: version, commit: commit)
    }
}
