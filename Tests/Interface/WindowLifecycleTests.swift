// SPDX-License-Identifier: MIT
#if os(macOS)
import AppKit
import CryptoKit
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

    func testSourceEditingAndPersistence() throws {
        continueAfterFailure = false
        let (app, _) = try launchFixture()
        try exerciseSourceEditor(in: app)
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
        let engineRevision = try XCTUnwrap(engineLine.split(separator: "-").last)
        let patch = root.appendingPathComponent("scripts/go-bridge/wireguard-\(engineRevision).diff")
        let patchDigest = SHA256.hash(data: try Data(contentsOf: patch)).prefix(6).map { String(format: "%02x", $0) }.joined()
        let engineVersion = engineRevision.prefix(8) + "+" + patchDigest
        for (id, expected) in [("about-version", version), ("about-build", build), ("about-engine", String(engineVersion)),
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

final class MobileSourceEditorTests: XCTestCase {
    func testSourceEditingAndPersistence() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.frame.width > app.frame.height
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 10), .completed)
        }
        try exerciseSourceEditor(in: app)
    }
}
#endif

private func exerciseSourceEditor(in app: XCUIApplication) throws {
    let profile = app.descendants(matching: .any).matching(identifier: "profile-Studio").firstMatch
    #if os(iOS)
    if UIDevice.current.userInterfaceIdiom == .pad {
        let showSidebar = app.buttons["Show Sidebar"].firstMatch
        if showSidebar.exists && showSidebar.isHittable { showSidebar.tap() }
    }
    #endif
    XCTAssertTrue(profile.wait(for: \.isHittable, toEqual: true, timeout: 10))
    func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
    #if os(iOS)
    if UIDevice.current.userInterfaceIdiom == .pad {
        profile.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
    } else { press(profile) }
    #else
    press(profile)
    #endif
    let studio = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND (label == %@ OR value == %@)",
                                                      "tunnel-hero-name", "Studio", "Studio")).firstMatch
    let visibleNames = app.staticTexts.matching(identifier: "tunnel-hero-name")
    XCTAssertTrue(studio.waitForExistence(timeout: 5),
                  "Studio row at \(profile.frame) in \(app.frame), inspectors \(visibleNames.allElementsBoundByIndex.map(\.label))")
    func edit() {
        #if os(macOS)
        app.typeKey("e", modifierFlags: .command)
        #else
        let button = app.buttons["Edit"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        #endif
    }
    edit()
    let name = app.textFields["configuration-name"].firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    XCTAssertEqual(name.value as? String, "Studio")
    #if os(iOS)
    if UIDevice.current.userInterfaceIdiom == .pad && profile.exists && profile.isHittable {
        XCTAssertGreaterThan(name.frame.minX, profile.frame.maxX)
    }
    #endif

    let source = app.textViews["configuration-source"].firstMatch
    let sourceAction = app.buttons["editor-source"].firstMatch
    let cancel = app.buttons["editor-source-cancel"].firstMatch
    let apply = app.buttons["editor-source-apply"].firstMatch
    let address = app.textFields["configuration-addresses"].firstMatch
    let originalAddress = try XCTUnwrap(address.value as? String)
    let newAddress = "192.0.2.228/32"
    XCTAssertNotEqual(originalAddress, newAddress)

    func enterSource(_ text: String) {
        press(sourceAction)
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable && apply.isHittable)
        XCTAssertLessThan(cancel.frame.maxX, apply.frame.minX)
        #if os(iOS)
        XCTAssertGreaterThanOrEqual(cancel.frame.minX, source.frame.minX - 4)
        XCTAssertLessThanOrEqual(apply.frame.maxX, source.frame.maxX + 4)
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.04)).tap()
        #else
        source.click()
        #endif
        source.typeKey("a", modifierFlags: .command)
        source.typeText(text)
        #if os(iOS)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable && apply.isHittable)
        #endif
    }

    // Only type a disposable fixture into the isolated preview. No real profile is read or exported.
    let key = Data(repeating: 0x47, count: 32).base64EncodedString()
    let valid = "[Interface]\nPrivateKey = \(key)\nAddress = \(newAddress)\n"
    enterSource("[Interface]\nUnknownSetting = invalid\n")
    press(apply)
    XCTAssertTrue(app.staticTexts["configuration-source-error"].firstMatch.waitForExistence(timeout: 5))
    press(cancel)
    XCTAssertTrue(source.waitForNonExistence(timeout: 5))
    XCTAssertEqual(address.value as? String, originalAddress)

    enterSource(valid)
    press(apply)
    XCTAssertTrue(source.waitForNonExistence(timeout: 5))
    #if os(iOS)
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    #endif
    XCTAssertEqual(address.value as? String, newAddress)
    press(app.buttons["editor-save"].firstMatch)
    XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    let selected = app.staticTexts["tunnel-hero-name"].firstMatch
    XCTAssertTrue(selected.waitForExistence(timeout: 5))
    #if os(macOS)
    XCTAssertEqual(selected.value as? String, "Studio")
    #else
    XCTAssertEqual(selected.label, "Studio")
    #endif
    edit()
    XCTAssertTrue(address.waitForExistence(timeout: 5))
    XCTAssertEqual(address.value as? String, newAddress)
    press(app.buttons["editor-cancel"].firstMatch)
}
