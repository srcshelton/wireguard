// SPDX-License-Identifier: MIT
import SwiftUI

struct MacAbout: View {
    private let bundle = Bundle.main
    private let licence = Bundle.main.url(forResource: "COPYING", withExtension: nil)
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    @State private var showingLicence = false

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSWorkspace.shared.icon(forFile: bundle.bundlePath))
                    .resizable().scaledToFit().frame(width: 80, height: 80)
                    .accessibilityHidden(true)
                Text("WireGuard").font(.system(size: 25, weight: .bold))
            }

            VStack(spacing: 7) {
                metadata("macAboutVersion", info("CFBundleShortVersionString"), id: "about-version")
                Divider()
                metadata("macAboutBuild", info("CFBundleVersion"), id: "about-build")
                if let revision = sourceRevision {
                    Divider()
                    metadata("macAboutRevision", revision, id: "about-source-revision")
                }
                Divider()
                metadata("macAboutEngine", WIREGUARD_GO_VERSION, id: "about-engine")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 5) {
                ForEach(info("NSHumanReadableCopyright").components(separatedBy: .newlines), id: \.self) { notice in
                    Text(verbatim: notice)
                }
                Text(tr(format: "macAboutTrademarks", "Jason\u{00A0}A.\u{00A0}Donenfeld"))
                    .foregroundStyle(.secondary).padding(.top, 3)
                    .accessibilityIdentifier("about-trademarks")
            }
            .font(.caption).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)

            HStack(spacing: 18) {
                Link(tr("macAboutProject"), destination: URL(string: "https://www.wireguard.com/")!)
                Button(tr("macAboutLicence")) { showingLicence = true }
                    .accessibilityIdentifier("about-license")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: 332)
        .sheet(isPresented: $showingLicence) { licenceSheet }
    }

    private var sourceRevision: String? {
        guard let revision = bundle.infoDictionary?["WGSourceRevision"] as? String,
              revision.count >= 12, revision.allSatisfy(\.isHexDigit) else { return nil }
        let abbreviated = String(revision.prefix(12))
        return bundle.infoDictionary?["WGSourceModified"] as? String == "YES"
            ? tr(format: "macAboutModifiedRevision", abbreviated) : abbreviated
    }

    private func info(_ key: String) -> String {
        bundle.infoDictionary?[key] as? String ?? "—"
    }

    private func metadata(_ label: String, _ value: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(tr(label)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Text(verbatim: value).monospacedDigit().multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                .textSelection(.enabled).accessibilityIdentifier(id)
        }
        .font(.callout)
    }

    private var licenceSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("macAboutLicence")).font(.title2.bold())
            ScrollView {
                Text(verbatim: licence ?? tr("macAboutLicenceUnavailable"))
                    .font(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("about-license-text")
            }
            Divider()
            HStack {
                Spacer()
                Button(tr("macAboutDone")) { showingLicence = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onExitCommand { showingLicence = false }
        .padding(22).frame(width: 520, height: 420)
    }
}
