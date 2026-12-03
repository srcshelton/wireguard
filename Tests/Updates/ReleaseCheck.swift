// SPDX-License-Identifier: MIT

import Foundation

@main
enum ReleaseCheckTests {
    static func main() async throws {
        let sha = String(repeating: "a", count: 40)
        let version = MacReleaseCheck.Version("1.0.16-27")!
        let published = MacReleaseCheck.Release(version: version, commit: sha)
        precondition(MacReleaseCheck.Version("1.0.9-99")! < version)
        precondition(MacReleaseCheck.Version("1.0.16-9")! < version)
        precondition(MacReleaseCheck.Version("1.0.16-028") == nil)
        precondition(MacReleaseCheck.Version("1.0.16-27/elsewhere") == nil)
        precondition(MacReleaseCheck.compare(published, installed: version, commit: sha, modified: "NO") == .latestSource)
        precondition(MacReleaseCheck.compare(published, installed: version, commit: sha, modified: "YES") == .unverifiedSource)
        precondition(MacReleaseCheck.compare(published, installed: version, commit: nil, modified: nil) == .unverifiedSource)
        precondition(MacReleaseCheck.compare(published, installed: version, commit: String(repeating: "b", count: 40),
                                             modified: "NO") == .differentSource)
        precondition(MacReleaseCheck.compare(published, installed: .init("1.0.17-28"), commit: sha, modified: "NO") == .newerLocalVersion)
        precondition(MacReleaseCheck.compare(published, installed: .init("1.0.16-26"), commit: sha, modified: "NO") == .newerRelease)

        let release = #"{"tag_name":"1.0.16-27","draft":false,"prerelease":false,"target_commitish":"master"}"#
        struct Fixture {
            let path: String
            let status: Int
            let body: String

            init(_ path: String, _ status: Int, _ body: String) {
                self.path = path
                self.status = status
                self.body = body
            }
        }
        func resolve(_ fixtures: [Fixture]) async throws -> MacReleaseCheck.Release? {
            var replies = fixtures
            let result = try await MacReleaseCheck.latest { request in
                let reply = replies.removeFirst()
                let url = URL(string: "https://api.github.com/repos/srcshelton/wireguard/" + reply.path)!
                precondition(request.url == url && request.value(forHTTPHeaderField: "Authorization") == nil)
                let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(reply.body.utf8), response)
            }
            precondition(replies.isEmpty)
            return result
        }
        let result = try await resolve([.init("releases/latest", 200, release), .init("commits/1.0.16-27", 200, sha)])
        precondition(result?.commit == sha && result?.page.absoluteString == "https://github.com/srcshelton/wireguard/releases/tag/1.0.16-27")
        for list in ["[]", #"[{"tag_name":"2.0.0-beta","draft":false,"prerelease":true}]"#] {
            let unpublished = try await resolve([.init("releases/latest", 404, ""), .init("releases?per_page=1", 200, list)])
            precondition(unpublished == nil)
        }
        let failures: [[Fixture]] = [
            [.init("releases/latest", 403, "")],
            [.init("releases/latest", 404, ""), .init("releases?per_page=1", 404, "")],
            [.init("releases/latest", 200, "invalid")],
            [.init("releases/latest", 200, release), .init("commits/1.0.16-27", 200, "wrong SHA")],
            [.init("releases/latest", 200, release), .init("commits/1.0.16-27", 404, "")]
        ]
        for fixture in failures {
            do {
                _ = try await resolve(fixture)
                fatalError("accepted an unavailable or malformed release")
            } catch {}
        }
        print("Release tags, source comparisons, unpublished releases and failure handling passed.")
    }
}
