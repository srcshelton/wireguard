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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wireguard-editor-" + UUID().uuidString)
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
        XCTAssertTrue(app.buttons["Add a tunnel"].firstMatch.waitForExistence(timeout: 10))
        app.activate()
        app.typeKey("n", modifierFlags: .command)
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
        let addresses = app.textFields.matching(identifier: "configuration-addresses")
        app.buttons["configuration-addresses-add"].click()
        let ipv6 = addresses.element(boundBy: 1)
        XCTAssertTrue(ipv6.waitForExistence(timeout: 5))
        ipv6.click()
        // Use native shifted keystrokes for IPv6 punctuation in the Mac field.
        ipv6.typeText("2001")
        app.typeKey(";", modifierFlags: .shift)
        ipv6.typeText("db8")
        app.typeKey(";", modifierFlags: .shift)
        app.typeKey(";", modifierFlags: .shift)
        ipv6.typeText("99/128")
        app.buttons["configuration-addresses-add"].click()
        let third = addresses.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        let removals = app.buttons.matching(identifier: "configuration-addresses-remove")
        XCTAssertEqual(removals.count, 2)
        app.buttons["configuration-addresses-add"].click()
        XCTAssertEqual(addresses.count, 3)
        third.click()
        third.typeText("1")
        XCTAssertEqual(removals.count, 3)
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(removals.count, 2)
        third.typeText("203.0.113.42/32")
        let removeThird = app.buttons.matching(identifier: "configuration-addresses-remove").element(boundBy: 2)
        removeThird.click()
        let identified = app.buttons["configuration-addresses-remove-confirm"].firstMatch
        let confirmRemoval = identified.waitForExistence(timeout: 2) ? identified :
            app.sheets.containing(.staticText, identifier: "203.0.113.42/32").buttons["Delete"].firstMatch
        XCTAssertTrue(confirmRemoval.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(confirmRemoval.waitForNonExistence(timeout: 5))
        XCTAssertEqual(third.value as? String, "203.0.113.42/32")
        removeThird.click()
        XCTAssertTrue(confirmRemoval.waitForExistence(timeout: 5))
        confirmRemoval.click()
        XCTAssertTrue(third.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "192.0.2.99/32")
        XCTAssertEqual(ipv6.value as? String, "2001:db8::99/128")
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
        XCTAssertTrue(exported.contains("192.0.2.99/32, 2001:db8::99/128"))
        XCTAssertFalse(exported.contains("[Peer]"))
        XCTAssertFalse(exported.contains("192.0.2.1/32"))
        let permissions = try FileManager.default.attributesOfItem(atPath: output.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tunnel-hero-name"].firstMatch.value as? String, "Imported")
    }

    func testArchiveChoosesOneProfileAndPreservesTheDraftOnCancel() throws {
        continueAfterFailure = false
        let fixture = try XCTUnwrap(ProcessInfo.processInfo.environment["WIREGUARD_UI_TEST_APP"])
        let app = XCUIApplication(url: URL(fileURLWithPath: fixture))
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let inputs = directory.appendingPathComponent("Profiles")
        try files.createDirectory(at: inputs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        addTeardownBlock {
            if app.state != .notRunning { app.terminate() }
            try files.removeItem(at: directory)
        }
        for profile in ["First", "Second", "Unreadable"] {
            let key = Curve25519.KeyAgreement.PrivateKey().rawRepresentation.base64EncodedString()
            let contents = profile == "Unreadable" ? "invalid" : "[Interface]\nPrivateKey = \(key)\n"
            XCTAssertTrue(files.createFile(atPath: inputs.appendingPathComponent(profile + ".conf").path,
                                           contents: Data(contents.utf8), attributes: [.posixPermissions: 0o600]))
        }
        // Foundation supplies a ZIP representation of a directory coordinated for upload.
        let archive = directory.appendingPathComponent("Profiles.zip")
        var coordinationError: NSError?
        var copied: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: inputs, options: .forUploading, error: &coordinationError) { representation in
            copied = Result { try files.copyItem(at: representation, to: archive) }
        }
        if let coordinationError { throw coordinationError }
        try XCTUnwrap(copied).get()
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)

        app.launch()
        let add = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.click()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.click()
        name.typeText("Original draft")
        let choose = {
            app.buttons["editor-import"].click()
            self.goTo(archive, in: app)
            app.typeKey(.return, modifierFlags: [])
        }
        choose()
        let second = app.buttons["archive-profile-1"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["archive-skipped"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Original draft")
        choose()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.click()
        let replace = app.buttons["Replace draft"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        replace.click()
        let imported = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Second"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [imported], timeout: 5), .completed)
        XCTAssertTrue(app.staticTexts["editor-import-notice"].exists)
        app.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile-Second"].exists)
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
        let addAddress = app.buttons["configuration-addresses-add"]
        // Accessibility geometry passes through floating-point coordinate transforms.
        for dimension in [addAddress.frame.width, addAddress.frame.height] {
            XCTAssertGreaterThanOrEqual(dimension, 44 - 0.000001)
        }
        let addresses = app.textFields.matching(identifier: "configuration-addresses")
        let remove = app.buttons["configuration-addresses-remove"].firstMatch
        XCTAssertFalse(remove.exists)
        addAddress.tap()
        XCTAssertEqual(addresses.count, 1)
        addresses.firstMatch.typeText("1")
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        addAddress.tap()
        XCTAssertEqual(addresses.count, 2)
        addAddress.tap()
        XCTAssertEqual(addresses.count, 2)
        let firstAddress = addresses.element(boundBy: 0)
        firstAddress.tap()
        firstAddress.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertEqual(addresses.count, 1)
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
        let homeAddress = app.textFields["configuration-addresses"].firstMatch
        XCTAssertTrue(homeAddress.exists)
        let saved = homeAddress.value as? String
        XCTAssertEqual(saved, "10.24.0.2/32")
        app.buttons["configuration-addresses-remove"].firstMatch.tap()
        let identified = app.buttons["configuration-addresses-remove-confirm"].firstMatch
        let confirmRemoval = identified.waitForExistence(timeout: 2) ? identified :
            app.sheets.containing(.staticText, identifier: "10.24.0.2/32").buttons["Delete"].firstMatch
        XCTAssertTrue(confirmRemoval.waitForExistence(timeout: 5))
        confirmRemoval.tap()
        XCTAssertTrue(homeAddress.waitForNonExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(homeAddress.waitForExistence(timeout: 5))
        XCTAssertEqual(homeAddress.value as? String, saved)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    }

    func testToolsWiFiEntryShowsRemovalOnlyForLiteralNetworkNames() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        addTeardownBlock { app.terminate() }

        app.buttons["Tunnel tools"].firstMatch.tap()
        app.navigationBars.buttons["Add"].firstMatch.tap()
        app.buttons["Create from scratch"].firstMatch.tap()
        let form = app.tables.firstMatch
        let addPeer = app.buttons["tool-add-peer"]
        for _ in 0..<5 where !addPeer.isHittable { form.swipeUp() }
        XCTAssertTrue(addPeer.isHittable)
        addPeer.tap()
        let removePeer = app.buttons["tool-remove-peer-1"]
        XCTAssertFalse(removePeer.exists)
        if !addPeer.isHittable { form.swipeDown() }
        addPeer.tap()
        XCTAssertFalse(app.staticTexts["Peer 2"].exists)
        let peerKey = app.textFields["tool-peer-public-key-1"]
        XCTAssertTrue(peerKey.waitForExistence(timeout: 5))
        peerKey.typeText("a")
        XCTAssertTrue(removePeer.waitForExistence(timeout: 5))
        peerKey.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(removePeer.waitForNonExistence(timeout: 5))
        peerKey.typeText("test draft")
        for _ in 0..<3 where !removePeer.isHittable { form.swipeDown() }
        XCTAssertTrue(removePeer.isHittable)
        removePeer.tap()
        let promptTypes: [XCUIElement.ElementType] = [.sheet, .popover, .alert]
        let prompts = app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@", promptTypes.map(\.rawValue)))
        let confirmPeer = prompts.buttons["Delete"].firstMatch
        XCTAssertTrue(confirmPeer.waitForExistence(timeout: 5))
        // UIKit can anchor this action sheet as a popover whose cancellation is a tap outside.
        let cancel = app.sheets.buttons["Cancel"].firstMatch
        if cancel.exists {
            cancel.tap()
        } else {
            let y = confirmPeer.frame.midY > app.frame.midY ? 0.12 : 0.85
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
        }
        XCTAssertTrue(confirmPeer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(removePeer.exists)
        removePeer.tap()
        confirmPeer.tap()
        XCTAssertTrue(removePeer.waitForNonExistence(timeout: 5))

        let wifi = app.cells.containing(.staticText, identifier: "Wi-Fi").switches.firstMatch
        for _ in 0..<4 where !wifi.isHittable { form.swipeUp() }
        XCTAssertTrue(wifi.isHittable)
        wifi.tap()
        app.staticTexts["SSIDs"].firstMatch.tap()
        app.staticTexts["Only these SSIDs"].firstMatch.tap()
        let insert = app.buttons["on-demand-add-network"]
        let table = app.tables.containing(.button, identifier: "on-demand-add-network").firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        let connected = app.buttons["on-demand-add-connected-network"]
        XCTAssertTrue(connected.isHittable)
        XCTAssertTrue(connected.label.contains("Simulator Wi-Fi"))
        connected.tap()
        XCTAssertTrue(connected.waitForNonExistence(timeout: 5))
        let connectedField = table.textFields.firstMatch
        XCTAssertEqual(connectedField.value as? String, "Simulator Wi-Fi")
        let connectedCell = table.cells.containing(.textField, identifier: nil).firstMatch
        connectedCell.buttons.firstMatch.tap()
        table.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(connected.waitForExistence(timeout: 5))
        insert.tap()
        let field = table.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let cell = table.cells.containing(.textField, identifier: nil).firstMatch
        let remove = cell.buttons.firstMatch
        XCTAssertFalse(remove.exists)
        field.typeText(" ")
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, " ")
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        insert.tap()
        XCTAssertEqual(table.textFields.count, 1)
        field.typeText("Lab, East")
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Lab, East")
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
