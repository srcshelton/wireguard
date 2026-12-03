// SPDX-License-Identifier: MIT
#if os(macOS)
import AppKit
import XCTest

final class WindowLifecycleTests: XCTestCase {
    private func launchFixture() throws -> (XCUIApplication, Bundle) {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["WIREGUARD_UI_TEST_APP"],
                                 "Run scripts/test-interface.sh with a macOS preview")
        let url = URL(fileURLWithPath: path)
        let bundle = try XCTUnwrap(Bundle(url: url))
        let app = XCUIApplication(url: url)
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { if app.state != .notRunning { app.terminate() } }
        XCTAssertTrue(app.buttons["Activate"].firstMatch.waitForExistence(timeout: 10))
        return (app, bundle)
    }

    func testImportFromOfficialWireGuardOpensFilePicker() throws {
        continueAfterFailure = false
        let (app, _) = try launchFixture()
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Import from Official WireGuard…"].click()
        let choose = app.buttons["Choose Export…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.click()
        let importButton = app.buttons["Import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(importButton.waitForNonExistence(timeout: 5))
    }

    func testFileMenuOffersTheArchiveFormatsInTheSavePanel() throws {
        continueAfterFailure = false
        let (app, _) = try launchFixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("WireGuard-archive-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        file.menuItems["Export Tunnels…"].click()
        let panel = app.sheets.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let popup = panel.popUpButtons.matching(NSPredicate(format: "value == %@ OR label == %@", "ZIP archive", "File format")).firstMatch
        XCTAssertTrue(popup.waitForExistence(timeout: 5))
        popup.click()
        let names = ["ZIP archive", "Tar archive", "Tar archive (gzip)", "Tar archive (bzip2)", "Tar archive (XZ)", "Tar archive (Zstandard)"]
        for name in names { XCTAssertTrue(app.menuItems[name].firstMatch.exists, name) }
        app.menuItems["Tar archive (XZ)"].firstMatch.click()
        XCTAssertTrue(panel.popUpButtons.matching(NSPredicate(format: "value == %@", "Tar archive (XZ)")).firstMatch.exists)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeKey("a", modifierFlags: .command)
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let output = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            return contents?.isEmpty == false
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [output], timeout: 15), .completed,
                       "Export did not appear; application alerts: " + app.alerts.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: ", "))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let archive = try XCTUnwrap(files.first { ["txz", "xz"].contains($0.pathExtension) },
                                    "Expected an XZ archive, found " + files.map(\.lastPathComponent).joined(separator: ", "))
        let magic = try Data(contentsOf: archive).prefix(6)
        XCTAssertEqual(Array(magic), [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00])
        let attributes = try FileManager.default.attributesOfItem(atPath: archive.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    }

    func testAboutShowsBundleAndLicenceInformation() throws {
        continueAfterFailure = false
        let (app, bundle) = try launchFixture()
        let appMenu = app.menuBars.menuBarItems["WireGuard"]
        let about = app.windows["wireguard-about"]
        appMenu.click()
        XCTAssertFalse(appMenu.menuItems["View Log"].exists)
        appMenu.menuItems["About WireGuard"].click()
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(about.frame.width, 350)
        appMenu.click()
        appMenu.menuItems["About WireGuard"].click()
        XCTAssertEqual(app.windows.matching(identifier: "wireguard-about").count, 1)

        let version = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let copyright = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String)
        let source = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "WGSourceRevision") as? String)
        let modified = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "WGSourceModified") as? String)
        XCTAssertTrue(["YES", "NO"].contains(modified))
        let revisionText = String(source.prefix(12)) + (modified == "YES" ? " · modified" : "")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let module = try String(contentsOf: root.appendingPathComponent("Sources/WireGuardKitGo/go.mod"), encoding: .utf8)
        let engineLine = try XCTUnwrap(module.split(separator: "\n").first {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("golang.zx2c4.com/wireguard v")
        })
        let engineRevision = try XCTUnwrap(engineLine.split(separator: "-").last).prefix(8)
        for (id, expected) in [("about-version", version), ("about-build", build), ("about-engine", String(engineRevision)),
                               ("about-source-revision", revisionText)] {
            let field = about.staticTexts[id].firstMatch
            XCTAssertEqual(field.value as? String, expected, "Incorrect About field " + id)
        }
        let notices = copyright.components(separatedBy: .newlines)
        XCTAssertTrue(notices.contains("Portions copyright © 2026 Stuart Shelton."))
        for notice in notices { XCTAssertTrue(about.staticTexts[notice].exists) }
        let trademarks = try XCTUnwrap(about.staticTexts["about-trademarks"].value as? String)
        XCTAssertTrue(trademarks.contains("Jason\u{00A0}A.\u{00A0}Donenfeld"))
        XCTAssertTrue(about.descendants(matching: .any).matching(identifier: "WireGuard project").firstMatch.exists)
        let panel = XCTAttachment(screenshot: about.screenshot())
        panel.name = "WireGuard About"
        panel.lifetime = .keepAlways
        add(panel)

        about.buttons["about-license"].click()
        let licence = about.descendants(matching: .any).matching(identifier: "about-license-text").firstMatch
        XCTAssertTrue(licence.waitForExistence(timeout: 5))
        let expectedLicence = try String(contentsOf: root.appendingPathComponent("COPYING"), encoding: .utf8)
        XCTAssertEqual((licence.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       expectedLicence.trimmingCharacters(in: .whitespacesAndNewlines))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(licence.waitForNonExistence(timeout: 5))
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Close"].firstMatch.click()
        XCTAssertTrue(about.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Activate"].firstMatch.isHittable)
    }

    func testCloseAndReopenPreserveTheSessionUntilQuit() throws {
        continueAfterFailure = false
        let (app, bundle) = try launchFixture()
        let id = try XCTUnwrap(bundle.bundleIdentifier)
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: id).first)
        let pid = running.processIdentifier
        app.typeKey("t", modifierFlags: .command)
        let active = app.buttons["Deactivate"].firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 5))

        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Close"].firstMatch.click()
        XCTAssertTrue(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(running.isTerminated)
        XCTAssertEqual(running.activationPolicy, .regular)
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Manage Tunnels"].firstMatch.click()
        XCTAssertTrue(active.waitForExistence(timeout: 5))

        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(running.isTerminated)
        XCTAssertEqual(running.activationPolicy, .regular)
        let reopened = expectation(description: "Launch Services reopens the same fixture")
        let options = NSWorkspace.OpenConfiguration()
        options.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: bundle.bundleURL, configuration: options) { result, error in
            XCTAssertNil(error)
            XCTAssertEqual(result?.processIdentifier, pid)
            reopened.fulfill()
        }
        wait(for: [reopened], timeout: 10)
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tunnel-hero-name"].firstMatch.value as? String, "Home")

        app.typeKey("q", modifierFlags: .command)
        let confirmation = app.sheets.firstMatch
        let cancel = confirmation.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(active.isHittable)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(confirmation.buttons["Quit WireGuard"].waitForExistence(timeout: 5))
        confirmation.buttons["Quit WireGuard"].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
    }
}
#elseif os(iOS)
import UIKit
import XCTest

final class TabletEditorTests: XCTestCase {
    func testEditSourceWithKeyboardAndReturnToSelectedTunnel() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Uses the full-width tablet sidebar")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        let profile = app.descendants(matching: .any).matching(identifier: "profile-Studio").firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        profile.tap()
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Studio")
        XCTAssertGreaterThan(name.frame.minX, profile.frame.maxX)
        app.buttons["editor-source"].firstMatch.tap()
        let source = app.textViews["configuration-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        let cancel = app.buttons["editor-source-cancel"].firstMatch
        let apply = app.buttons["editor-source-apply"].firstMatch
        XCTAssertTrue(cancel.isHittable && apply.isHittable)
        XCTAssertLessThan(cancel.frame.maxX, apply.frame.minX)
        // Both the adaptive sheet header and its source field are inset.
        // The compact sheet can appear inside a regular-width iPad window.
        XCTAssertGreaterThanOrEqual(cancel.frame.minX, source.frame.minX - 4)
        XCTAssertLessThanOrEqual(apply.frame.maxX, source.frame.maxX + 4)
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.04)).tap()
        source.typeText("\nUnknownSetting = invalid\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(cancel.isHittable && apply.isHittable)
        apply.tap()
        XCTAssertTrue(app.staticTexts["configuration-source-error"].firstMatch.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(source.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Studio")
        app.buttons["editor-cancel"].firstMatch.tap()
        let selected = app.staticTexts["tunnel-hero-name"].firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.label, "Studio")
    }
}
#endif
