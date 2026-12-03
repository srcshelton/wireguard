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
        let addProfile = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(addProfile.waitForExistence(timeout: 10))
        app.activate()
        addProfile.click()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        try attachConcealedEditor(app, title: "New configuration")
        name.enterDraftName("Keep this draft", in: app)

        let importFile = {
            app.buttons["editor-import"].click()
            self.open(file, in: app)
        }
        importFile()
        let replace = app.windows.buttons["Replace draft"].firstMatch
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
        ipv6.typeText("3fff")
        app.typeKey(";", modifierFlags: .shift)
        ipv6.typeText("1")
        app.typeKey(";", modifierFlags: .shift)
        app.typeKey(";", modifierFlags: .shift)
        ipv6.typeText("99/128")
        app.buttons["configuration-addresses-add"].click()
        let third = addresses.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        let removals = app.buttons.matching(identifier: "configuration-addresses-remove")
        XCTAssertEqual(removals.count, 2)
        let addAddress = app.buttons["configuration-addresses-add"].firstMatch
        XCTAssertGreaterThan(addAddress.frame.width, 0)
        for minus in removals.allElementsBoundByIndex {
            XCTAssertGreaterThan(minus.frame.width, 0)
            XCTAssertEqual(addAddress.frame.midX, minus.frame.midX, accuracy: 1)
        }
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
        XCTAssertEqual(ipv6.value as? String, "3fff:1::99/128")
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
        XCTAssertTrue(exported.contains("192.0.2.99/32, 3fff:1::99/128"))
        XCTAssertFalse(exported.contains("[Peer]"))
        XCTAssertFalse(exported.contains("192.0.2.1/32"))
        let permissions = try FileManager.default.attributesOfItem(atPath: output.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        app.windows.buttons["editor-cancel"].firstMatch.click()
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
        app.activate()
        add.click()
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.enterDraftName("Original draft", in: app)
        let choose = {
            app.buttons["editor-import"].click()
            self.open(archive, in: app)
        }
        choose()
        let second = app.windows.descendants(matching: .any).matching(identifier: "archive-profile-1").firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["archive-skipped"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Original draft")
        choose()
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.click()
        let replace = app.windows.buttons["Replace draft"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        replace.click()
        let imported = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Second"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [imported], timeout: 5), .completed)
        XCTAssertTrue(app.staticTexts["editor-import-notice"].exists)
        app.windows.buttons["editor-cancel"].firstMatch.click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile-Second"].exists)
    }

    func testProfileEditorCommitsOnDemandAndRoutingTogether() throws {
        continueAfterFailure = false
        let fixture = try XCTUnwrap(ProcessInfo.processInfo.environment["WIREGUARD_UI_TEST_APP"])
        let app = XCUIApplication(url: URL(fileURLWithPath: fixture))
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wireguard-options-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock {
            app.terminate()
            try FileManager.default.removeItem(at: directory)
        }
        let file = directory.appendingPathComponent("OptionsSample.conf")
        let key = Curve25519.KeyAgreement.PrivateKey().rawRepresentation.base64EncodedString()
        let peer = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        let config = "[Interface]\nPrivateKey = \(key)\nDNS = 10.8.0.53, office.example\nDNSMatchDomains = internal.example\n[Peer]\nPublicKey = \(peer)\nAllowedIPs = 0.0.0.0/0, 3fff:1::/64\n"
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data(config.utf8), attributes: [.posixPermissions: 0o600]))
        app.launch()
        let addProfile = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(addProfile.waitForExistence(timeout: 10))
        app.activate()
        addProfile.click()
        let sheet = app.sheets.firstMatch
        let name = sheet.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let fileAction = sheet.buttons["editor-import"].firstMatch
        let sourceAction = sheet.buttons["editor-source"].firstMatch
        XCTAssertEqual(fileAction.frame.midY, sourceAction.frame.midY, accuracy: 4)
        fileAction.click()
        goTo(file, in: app)
        app.typeKey(.return, modifierFlags: [])
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "OptionsSample"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 5), .completed)
        func verifyDNS() {
            XCTAssertEqual(sheet.textFields["configuration-dns"].firstMatch.value as? String, "10.8.0.53")
            XCTAssertEqual(sheet.textFields["configuration-search-domains"].firstMatch.value as? String, "office.example")
            XCTAssertEqual(sheet.textFields["configuration-match-domains"].firstMatch.value as? String, "internal.example")
        }
        verifyDNS()
        let addPeer = sheet.buttons["editor-add-peer"].firstMatch
        let removePeer = sheet.buttons["editor-remove-peer"].firstMatch
        sheet.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -950)
        XCTAssertGreaterThan(addPeer.frame.width, 0)
        XCTAssertGreaterThan(removePeer.frame.width, 0)
        XCTAssertEqual(addPeer.frame.midX, removePeer.frame.midX, accuracy: 1)

        let ethernet = sheet.descendants(matching: .any).matching(identifier: "on-demand-ethernet").firstMatch
        let wifi = sheet.descendants(matching: .any).matching(identifier: "on-demand-wifi").firstMatch
        let exclude = sheet.descendants(matching: .any).matching(identifier: "editor-exclude-private").firstMatch
        let scroll = sheet.scrollViews.firstMatch
        func openOptions() {
            scroll.scroll(byDeltaX: 0, deltaY: -950)
            let onDemand = sheet.buttons["editor-on-demand"].firstMatch
            XCTAssertTrue(onDemand.waitForExistence(timeout: 5))
            // The label and empty middle of a disclosure row both toggle the section.
            onDemand.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5)).click()
            XCTAssertTrue(ethernet.waitForExistence(timeout: 5))
            let routing = sheet.buttons["editor-routing"].firstMatch
            scroll.scroll(byDeltaX: 0, deltaY: -750)
            routing.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5)).click()
            XCTAssertTrue(exclude.waitForExistence(timeout: 5))
            scroll.scroll(byDeltaX: 0, deltaY: -650)
            XCTAssertTrue(exclude.isEnabled)
        }
        func state(_ control: XCUIElement) -> String { String(describing: control.value ?? "") }
        openOptions()
        XCTAssertEqual(state(ethernet), "0")
        XCTAssertEqual(state(exclude), "0")
        ethernet.click()
        exclude.click()
        XCTAssertEqual(state(ethernet), "1")
        XCTAssertEqual(state(exclude), "1")
        sheet.buttons["editor-save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        app.typeKey("e", modifierFlags: .command)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        verifyDNS()
        let advanced = sheet.buttons["editor-advanced"].firstMatch
        for _ in 0..<5 where !scroll.frame.contains(CGPoint(x: advanced.frame.midX, y: advanced.frame.midY)) {
            scroll.scroll(byDeltaX: 0, deltaY: advanced.frame.midY > scroll.frame.maxY ? -240 : 240)
        }
        advanced.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(sheet.secureTextFields["configuration-key"].waitForExistence(timeout: 5))
        advanced.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        openOptions()
        XCTAssertEqual(state(ethernet), "1")
        XCTAssertEqual(state(exclude), "1")
        ethernet.click()
        exclude.click()
        sheet.buttons["editor-cancel"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        app.typeKey("e", modifierFlags: .command)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        openOptions()
        XCTAssertEqual(state(ethernet), "1")
        XCTAssertEqual(state(exclude), "1")
        wifi.click()
        let picker = sheet.popUpButtons["on-demand-network-rule"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["Only these networks"].firstMatch.click()
        let network = sheet.textFields["on-demand-network-name"].firstMatch
        XCTAssertTrue(network.waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["editor-save"].isEnabled)
        network.click()
        network.typeText("Lab, East")
        sheet.buttons["editor-save"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        app.typeKey("e", modifierFlags: .command)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        openOptions()
        XCTAssertEqual(network.value as? String, "Lab, East")
        XCTAssertEqual(picker.value as? String, "Only these networks")
        XCTAssertEqual(state(exclude), "1")
        try attachConcealedEditor(app, title: "Profile connection options")
        sheet.buttons["editor-cancel"].click()
    }

    private func open(_ url: URL, in app: XCUIApplication) {
        let open = app.windows.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        goTo(url, in: app)
        // Some AppKit releases open a file directly from the Go to Folder sheet.
        if open.exists {
            XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            open.click()
            XCTAssertTrue(open.waitForNonExistence(timeout: 10))
        }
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
        addresses.firstMatch.tap()
        addresses.firstMatch.typeText("1")
        XCTAssertEqual(addresses.firstMatch.value as? String, "1")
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
        app.buttons["editor-cancel"].firstMatch.tap()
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
        app.buttons["editor-cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(homeAddress.waitForExistence(timeout: 5))
        XCTAssertEqual(homeAddress.value as? String, saved)
        app.buttons["editor-cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    }

    private func mobileApp(isolatedLog: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        if isolatedLog { app.launchEnvironment["WIREGUARD_ISOLATED_UI_TEST_LOG"] = "1" }
        app.launch()
        addTeardownBlock { app.terminate() }
        return app
    }

    private func reveal(_ element: XCUIElement, in scroller: XCUIElement) {
        for _ in 0..<12 {
            let viewport = scroller.frame
            let target = element.exists ? element.frame : .zero
            if !target.isEmpty && viewport.intersects(target) && element.isHittable { return }
            // Focusing a field can scroll past the next control, especially on the outer display.
            let towardBottom = target.isEmpty || target.midY > viewport.midY
            if towardBottom { scroller.swipeUp(velocity: .slow) } else { scroller.swipeDown(velocity: .slow) }
        }
        XCTFail("Could not reveal \(element.identifier) at \(element.frame) in \(scroller.frame)")
    }

    func testNumericPortKeyboardCanBeDismissed() {
        let app = mobileApp()
        app.buttons["Add a tunnel"].firstMatch.tap()
        let form = app.scrollViews.containing(.textField, identifier: "configuration-name").firstMatch
        let advanced = app.buttons["editor-advanced"]
        reveal(advanced, in: form)
        advanced.tap()
        let port = app.textFields["configuration-port"].firstMatch
        reveal(port, in: form)
        port.tap()
        port.typeText("51820")
        XCTAssertEqual(port.value as? String, "51820")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        if UIDevice.current.userInterfaceIdiom == .pad {
            // iPad's full keyboard supplies its own dismissal key and supports Return.
            let dismiss = keyboard.descendants(matching: .any).matching(NSPredicate(
                format: "label IN[c] %@", ["Hide keyboard", "Dismiss keyboard"]
            )).firstMatch
            if dismiss.exists && dismiss.isHittable { dismiss.tap() } else { port.typeText("\n") }
        } else {
            let done = app.buttons["editor-keyboard-done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            let origin = keyboard.coordinate(withNormalizedOffset: .zero)
            let offset = CGVector(dx: done.frame.midX - keyboard.frame.minX, dy: done.frame.midY - keyboard.frame.minY)
            origin.withOffset(offset).tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(port.value as? String, "51820")
    }

    func testProfileInspectorAndEditorSecondaryViews() {
        let app = mobileApp()
        let profile = app.descendants(matching: .any).matching(identifier: "profile-Travel").firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        profile.tap()
        let active = app.switches["connection-active"].firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 8))
        XCTAssertEqual(active.value as? String, "0")
        active.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        let connected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: active)
        XCTAssertEqual(XCTWaiter.wait(for: [connected], timeout: 5), .completed)
        let title = app.staticTexts["tunnel-hero-name"].firstMatch
        XCTAssertTrue(title.isHittable)
        XCTAssertFalse(title.frame.intersects(active.frame))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Active mobile preview"
        attachment.lifetime = .keepAlways
        add(attachment)
        active.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        let edit = app.buttons["Edit"].firstMatch
        edit.tap()
        let source = app.buttons["editor-source"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        source.tap()
        let sourceView = app.textViews["configuration-source"]
        XCTAssertTrue(sourceView.waitForExistence(timeout: 5))
        app.buttons["editor-source-cancel"].firstMatch.tap()
        XCTAssertTrue(sourceView.waitForNonExistence(timeout: 5))
        let form = app.scrollViews.containing(.textField, identifier: "configuration-name").firstMatch
        let matchDomain = app.textFields["configuration-match-domains"].firstMatch
        let addDomain = app.buttons["configuration-match-domains-add"].firstMatch
        reveal(addDomain, in: form)
        addDomain.tap()
        matchDomain.typeText("private.example\n")
        XCTAssertEqual(matchDomain.value as? String, "private.example")
        let nextDomain = app.textFields.matching(identifier: "configuration-match-domains").element(boundBy: 1)
        XCTAssertTrue(nextDomain.waitForExistence(timeout: 5))
        nextDomain.tap()
        nextDomain.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let advanced = app.buttons["editor-advanced"]
        reveal(advanced, in: form)
        advanced.tap()
        advanced.tap()
        let peer = app.buttons["editor-peer-disclosure-0"]
        reveal(peer, in: form)
        peer.tap()
        let routes = app.buttons["peer-allowedIPs-add"]
        reveal(routes, in: form)
        let demand = app.buttons["editor-on-demand"]
        reveal(demand, in: form)
        demand.tap()
        let wifi = app.switches["on-demand-wifi"].firstMatch
        reveal(wifi, in: form)
        if wifi.value as? String != "1" {
            wifi.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(wifi.value as? String, "1")
        let rule = app.descendants(matching: .any).matching(identifier: "on-demand-network-rule").firstMatch
        reveal(rule, in: form)
        rule.tap()
        app.buttons["Only these networks"].firstMatch.tap()
        let addNetwork = app.buttons["add-on-demand-network"]
        reveal(addNetwork, in: form)
        addNetwork.tap()
        let network = app.textFields["on-demand-network-name"].firstMatch
        network.typeText("Example Wi-Fi\n")
        XCTAssertEqual(network.value as? String, "Example Wi-Fi")
        let routing = app.buttons["editor-routing"]
        reveal(routing, in: form)
        routing.tap()
        let excluded = app.switches["editor-exclude-private"].firstMatch
        reveal(excluded, in: form)
        XCTAssertTrue(excluded.isEnabled)
        let wasExcluded = excluded.value as? String
        excluded.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let savedRouting = excluded.value as? String
        XCTAssertNotEqual(savedRouting, wasExcluded)
        app.buttons["editor-save"].tap()
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 8))
        edit.tap()
        reveal(matchDomain, in: form)
        XCTAssertEqual(matchDomain.value as? String, "private.example")
        let server = app.textFields["configuration-dns"].firstMatch
        XCTAssertEqual(server.value as? String, "10.52.0.1")
        reveal(demand, in: form)
        demand.tap()
        reveal(network, in: form)
        XCTAssertEqual(wifi.value as? String, "1")
        XCTAssertEqual(network.value as? String, "Example Wi-Fi")
        reveal(routing, in: form)
        routing.tap()
        reveal(excluded, in: form)
        XCTAssertEqual(excluded.value as? String, savedRouting)
        app.buttons["editor-cancel"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
    }

    func testExportArchiveToFilesAndImportAProfileIntoADraft() {
        let app = mobileApp()
        let actions = app.buttons["browser-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        app.buttons["Export Tunnels…"].firstMatch.tap()
        app.buttons["Tar archive (gzip)"].firstMatch.tap()
        let saveFile = app.buttons["Save"].firstMatch
        XCTAssertTrue(saveFile.wait(for: \.isHittable, toEqual: true, timeout: 90))
        XCTAssertTrue(saveFile.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        saveFile.tap()
        XCTAssertTrue(saveFile.waitForNonExistence(timeout: 60))
        let add = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 15))
        add.tap()
        let importFile = app.buttons["editor-import"].firstMatch
        XCTAssertTrue(importFile.wait(for: \.isHittable, toEqual: true, timeout: 5))
        importFile.tap()
        let archive = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH[c] %@", "wireguard-export"
        )).firstMatch
        XCTAssertTrue(archive.wait(for: \.isHittable, toEqual: true, timeout: 90))
        archive.tap()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "archive-profile-"))
        let home = choices.matching(NSPredicate(format: "label == %@", "Home")).firstMatch
        XCTAssertTrue(home.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertEqual(choices.count, 5)
        home.tap()
        let name = app.textFields["configuration-name"].firstMatch
        let adopted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Home"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [adopted], timeout: 5), .completed)
        let scroll = app.scrollViews.containing(.textField, identifier: "configuration-name").firstMatch
        let address = app.textFields["configuration-addresses"].firstMatch
        reveal(address, in: scroll)
        XCTAssertEqual(address.value as? String, "10.24.0.2/32")
        let domain = app.textFields["configuration-match-domains"].firstMatch
        reveal(domain, in: scroll)
        XCTAssertEqual(domain.value as? String, "home.arpa")
        app.buttons["editor-cancel"].tap()
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testSidebarBulkSelectionKeepsProfilesOnCancel() {
        let app = mobileApp()
        let actions = app.buttons["browser-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        app.buttons["Select Tunnels…"].firstMatch.tap()
        let home = app.descendants(matching: .any).matching(identifier: "select-profile-Home").firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        let remove = app.buttons["remove-selected"].firstMatch
        XCTAssertTrue(remove.isEnabled)
        remove.tap()
        let prompt = app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@",
            [XCUIElement.ElementType.sheet, .alert, .popover].map(\.rawValue)))
        let cancelPrompt = prompt.buttons["Cancel"].firstMatch
        if cancelPrompt.exists {
            cancelPrompt.tap()
        } else {
            let confirmation = app.buttons["confirm-remove-profile"].firstMatch
            XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
            let y = confirmation.frame.midY > app.frame.midY ? 0.12 : 0.85
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
        }
        app.buttons["Cancel"].firstMatch.tap()
        let savedHome = app.descendants(matching: .any).matching(identifier: "profile-Home").firstMatch
        XCTAssertTrue(savedHome.exists)
        actions.tap()
        app.buttons["Select Tunnels…"].firstMatch.tap()
        let office = app.descendants(matching: .any).matching(identifier: "select-profile-Office").firstMatch
        home.tap()
        office.tap()
        remove.tap()
        let confirmation = app.buttons["confirm-remove-profile"].firstMatch
        XCTAssertTrue(confirmation.wait(for: \.isHittable, toEqual: true, timeout: 5))
        confirmation.tap()
        XCTAssertTrue(savedHome.waitForNonExistence(timeout: 5))
        let remaining = app.descendants(matching: .any).matching(identifier: "profile-Travel").firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "profile-Office").firstMatch.exists)
        XCTAssertFalse(app.tables["tools-profile-list"].exists)
    }

    func testBrowserLogCameraAndImportPicker() {
        let app = mobileApp(isolatedLog: true)
        let actions = app.buttons["browser-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        let log = app.buttons["view-log"].firstMatch
        XCTAssertTrue(log.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        log.tap()
        let rows = app.tables["activity-log-list"]
        XCTAssertTrue(rows.waitForExistence(timeout: 5))
        let fixture = rows.cells.matching(NSPredicate(format: "label CONTAINS %@", "Preview session started with simulated VPN connections.")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout: 10))
        let share = app.buttons["log-share"].firstMatch
        XCTAssertTrue(share.isEnabled)
        XCTAssertFalse(share.frame.intersects(fixture.frame))
        let clear = app.buttons["log-clear"].firstMatch
        clear.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(fixture.exists)
        clear.tap()
        app.alerts.buttons["Clear logs"].tap()
        XCTAssertTrue(app.staticTexts["log-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(share.isEnabled)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 5))
        actions.tap()
        app.buttons["Scan QR Code"].firstMatch.tap()
        let unavailable = app.alerts.containing(.staticText, identifier: "Camera Unsupported").firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
        unavailable.buttons["OK"].tap()
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(app.activityIndicators.count, 0, "Dismissing QR scanning must leave no loading indicator")
        actions.tap()
        app.buttons["Import Tunnels…"].firstMatch.tap()
        let picker = app.buttons.matching(NSPredicate(format: "label IN %@ OR identifier == %@", ["Cancel", "Close"], "CloseButton")).firstMatch
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 90))
        picker.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10))
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(app.tables["tools-profile-list"].exists)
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
