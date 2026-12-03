// SPDX-License-Identifier: MIT
#if os(macOS)
import AppKit
import CryptoKit
import XCTest

final class ConfigurationTransferTests: XCTestCase {
    func testImportIntoDraftAndExportOnlyCurrentEdits() throws {
        continueAfterFailure = false
        let fixture = try XCTUnwrap(ProcessInfo.processInfo.environment["WIREGUARD_UI_TEST_APP"])
        let app = XCUIApplication(url: URL(fileURLWithPath: fixture))
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("wireguard-editor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock {
            if app.state != .notRunning { app.terminate() }
            try FileManager.default.removeItem(at: directory)
        }
        let file = directory.appendingPathComponent("Imported.conf")
        let inputKey = Curve25519.KeyAgreement.PrivateKey().rawRepresentation.base64EncodedString()
        let input = "[Interface]\nPrivateKey = \(inputKey)\nAddress = 192.0.2.1/32\n"
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data(input.utf8), attributes: [.posixPermissions: 0o600]))
        app.launch()
        let plus = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        plus.click()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        try attachConcealedEditor(app, title: "New configuration")
        name.click()
        name.typeText("Keep this draft")

        let importFile = {
            app.buttons["editor-import"].click()
            self.goTo(file, in: app)
            app.typeKey(.return, modifierFlags: [])
        }
        importFile()
        let replace = app.buttons["Replace draft"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(replace.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Keep this draft")
        importFile()
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        replace.click()
        let adopted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Imported"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [adopted], timeout: 5), .completed)
        app.buttons["Save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))

        app.typeKey("e", modifierFlags: .command)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Imported")
        try attachConcealedEditor(app, title: "Edit configuration")
        let address = app.textFields["configuration-addresses"].firstMatch
        address.click()
        app.typeKey("a", modifierFlags: .command)
        address.typeText("192.0.2.99/32")
        name.click()
        app.typeKey("a", modifierFlags: .command)
        name.typeText("Current draft")

        app.buttons["editor-export"].click()
        goTo(directory, in: app)
        app.typeKey(.return, modifierFlags: [])
        let output = directory.appendingPathComponent("Current draft.conf")
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: output.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [written], timeout: 10), .completed)
        let exported = try String(contentsOf: output, encoding: .utf8)
        // Assertions expose no configuration contents, even when they fail.
        XCTAssertTrue(exported.contains("PrivateKey = " + inputKey))
        XCTAssertTrue(exported.contains("192.0.2.99/32"))
        XCTAssertFalse(exported.contains("[Peer]"))
        XCTAssertFalse(exported.contains("192.0.2.1/32"))
        let permissions = try FileManager.default.attributesOfItem(atPath: output.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tunnel-hero-name"].firstMatch.value as? String, "Imported")
    }

    private func goTo(_ url: URL, in app: XCUIApplication) {
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeKey("a", modifierFlags: .command)
        app.typeText(url.path)
        app.typeKey(.return, modifierFlags: [])
    }

    private func attachConcealedEditor(_ app: XCUIApplication, title: String) throws {
        XCTAssertFalse(app.textViews["configuration-source"].exists)
        XCTAssertFalse(app.secureTextFields["configuration-key"].exists)
        let editor = app.sheets.containing(.textField, identifier: "configuration-name").firstMatch
        XCTAssertTrue(editor.exists)
        let attachment = XCTAttachment(screenshot: editor.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#else
import XCTest

final class MobileConfigurationEditorTests: XCTestCase {
    func testNewAndEditOfferTheirOwnFileActions() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        addTeardownBlock { app.terminate() }
        let addButton = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 10))
        addButton.tap()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["editor-import"].exists)
        XCTAssertFalse(app.buttons["editor-export"].exists)
        attachConcealedScreen(app, title: "New configuration")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        let home = app.descendants(matching: .any).matching(identifier: "profile-Home").firstMatch
        if home.waitForExistence(timeout: 3) { home.tap() }
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Home")
        XCTAssertTrue(app.buttons["editor-export"].exists)
        XCTAssertFalse(app.buttons["editor-import"].exists)
        attachConcealedScreen(app, title: "Edit configuration")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    }

    private func attachConcealedScreen(_ app: XCUIApplication, title: String) {
        XCTAssertFalse(app.textViews["configuration-source"].exists)
        XCTAssertFalse(app.secureTextFields["configuration-key"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
