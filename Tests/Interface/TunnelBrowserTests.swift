// SPDX-License-Identifier: MIT
import XCTest
#if os(macOS)
import AppKit
#endif

final class TunnelBrowserTests: XCTestCase {
    private func application() throws -> XCUIApplication {
        #if os(macOS)
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["WIREGUARD_UI_TEST_APP"],
                                 "Run scripts/test-interface.sh macos or macos-legacy to create a disposable preview")
        return XCUIApplication(url: URL(fileURLWithPath: path))
        #else
        return XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        #endif
    }

    #if os(macOS)
    func testTunnelMenuActsOnSelectedPreviewProfile() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        let name = app.staticTexts["tunnel-hero-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.value as? String, "Home")
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Deactivate"].waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Activate"].waitForExistence(timeout: 5))
        let tunnelMenu = app.menuBars.menuBarItems["Tunnel"]
        tunnelMenu.click()
        app.menuItems["Edit…"].firstMatch.click()
        let field = app.textFields["configuration-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Home")
        app.buttons["Cancel"].click()
        tunnelMenu.click()
        app.menuItems["Delete Selected"].firstMatch.click()
        let cancel = app.sheets.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertEqual(name.value as? String, "Home")
    }

    private func checkListHeading(_ identifier: String, title: String, in app: XCUIApplication) throws {
        // A macOS sheet can expose headings below an AX wrapper that XCTest omits
        // from its StaticText query. Read the complete, role-independent snapshot.
        func find(_ id: String, in node: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if node.identifier == id { return node }
            for child in node.children {
                if let match = find(id, in: child) { return match }
            }
            return nil
        }
        let tree = try app.snapshot()
        let heading = try XCTUnwrap(find(identifier + "-heading", in: tree), "Missing heading for " + title)
        let button = try XCTUnwrap(find(identifier, in: tree), "Missing Add button for " + title)
        XCTAssertEqual(heading.label, title)
        XCTAssertEqual(button.elementType, .button)
        XCTAssertGreaterThan(heading.frame.width, 0)
        XCTAssertGreaterThan(button.frame.width, 0)
        XCTAssertEqual(button.frame.midY, heading.frame.midY, accuracy: 6)
        XCTAssertGreaterThanOrEqual(button.frame.minX, heading.frame.maxX - 1)
        XCTAssertLessThan(button.frame.minX - heading.frame.maxX, 12)
    }

    func testListButtonsStayBesideTheirHeadingsAndBlankPeersAreOptional() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        XCTAssertTrue(app.buttons["Add a tunnel"].firstMatch.waitForExistence(timeout: 10))
        app.activate()
        app.typeKey("n", modifierFlags: .command)
        let name = app.textFields["configuration-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let profile = "North Campus Engineering and Research Network"
        let editor = app.sheets.firstMatch
        try checkListHeading("configuration-addresses-add", title: "Addresses", in: app)
        let scroll = editor.scrollViews.firstMatch
        scroll.scroll(byDeltaX: 0, deltaY: -600)
        try checkListHeading("editor-add-peer", title: "Peers", in: app)
        let addPeer = editor.buttons["editor-add-peer"].firstMatch
        addPeer.click()
        addPeer.click()
        XCTAssertEqual(editor.textFields.matching(identifier: "peer-publicKey").count, 1)
        XCTAssertFalse(editor.buttons["editor-remove-peer"].exists)
        // Editing a profile name can open a native text-services panel over the list heading.
        // Keep text entry separate from the layout check and save with the normal shortcut.
        scroll.scroll(byDeltaX: 0, deltaY: 800)
        name.click()
        name.typeText(profile)
        app.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tunnel-hero-name"].firstMatch.value as? String, profile)

        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.buttons["connection-options"].click()
        let options = settings.sheets.firstMatch
        let title = options.descendants(matching: .any).matching(identifier: "connection-options-title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Connection options for " + profile)
        XCTAssertTrue(options.staticTexts["On-demand activation for " + profile].exists)
        let picker = options.popUpButtons["connection-profile"].firstMatch
        XCTAssertEqual(picker.value as? String, profile)
        picker.click()
        app.typeKey("h", modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Connection options for Home"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 5), .completed)
        XCTAssertTrue(options.staticTexts["On-demand activation for Home"].exists)
    }

    func testSettingsEditsOnDemandAndCancelsRemoval() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        XCTAssertTrue(app.buttons["Activate"].firstMatch.waitForExistence(timeout: 10))
        app.activate()
        let office = app.buttons["profile-Office"].firstMatch
        XCTAssertTrue(office.isHittable)
        // Click the sidebar row's label, including when running the Intel preview under Rosetta.
        office.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click()
        XCTAssertEqual(app.staticTexts["tunnel-hero-name"].firstMatch.value as? String, "Office")
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.buttons["export-configurations"].isEnabled)
        let actions = ["import-configurations", "export-configurations", "manage-profiles", "connection-options", "view-log"]
            .map { settings.buttons[$0].firstMatch }
        let reference = actions[0].frame
        XCTAssertGreaterThan(reference.width, 24)
        for action in actions.dropFirst() {
            XCTAssertEqual(action.frame.width, reference.width, accuracy: 1)
            XCTAssertEqual(action.frame.maxX, reference.maxX, accuracy: 1)
        }

        let summary = settings.staticTexts["connection-options-summary"]
        XCTAssertTrue((summary.value as? String)?.contains("Office") == true)
        let settingsPanel = XCTAttachment(screenshot: settings.screenshot())
        settingsPanel.name = "WireGuard Settings"
        settingsPanel.lifetime = .keepAlways
        add(settingsPanel)
        XCTAssertFalse(settings.descendants(matching: .any).matching(identifier: "connection-profile").firstMatch.exists)
        let configure = settings.buttons["connection-options"]
        configure.click()
        let ethernet = app.descendants(matching: .any).matching(identifier: "on-demand-ethernet").firstMatch
        XCTAssertTrue(ethernet.waitForExistence(timeout: 5))
        let picker = settings.sheets.descendants(matching: .any).matching(identifier: "connection-profile").firstMatch
        XCTAssertEqual(picker.value as? String, "Office")
        XCTAssertTrue(settings.sheets.staticTexts["On-demand activation for Office"].exists)
        let previous = String(describing: try XCTUnwrap(ethernet.value))
        ethernet.click()
        let updated = String(describing: try XCTUnwrap(ethernet.value))
        XCTAssertNotEqual(previous, updated)
        let wifi = app.descendants(matching: .any).matching(identifier: "on-demand-wifi").firstMatch
        if String(describing: try XCTUnwrap(wifi.value)) == "0" { wifi.click() }
        let mode = settings.sheets.popUpButtons["on-demand-network-rule"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        func selectMode(_ title: String) {
            mode.click()
            let item = app.menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 3))
            item.click()
            XCTAssertEqual(mode.value as? String, title)
        }
        selectMode("Only these networks")
        let networkName = app.textFields["on-demand-network-name"].firstMatch
        func revealNetworkName() {
            if !networkName.exists || !networkName.isHittable {
                // Grouped Form materialises the network rows below the mode picker on scroll.
                settings.sheets.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -320)
            }
            XCTAssertTrue(networkName.waitForExistence(timeout: 5))
        }
        revealNetworkName()
        let removeNetwork = app.buttons["remove-on-demand-network"].firstMatch
        XCTAssertFalse(removeNetwork.exists)
        let addNetwork = app.buttons["add-on-demand-network"].firstMatch
        addNetwork.click()
        addNetwork.click()
        XCTAssertEqual(app.textFields.matching(identifier: "on-demand-network-name").count, 1)
        networkName.click()
        networkName.typeText(" ")
        XCTAssertTrue(removeNetwork.waitForExistence(timeout: 5))
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(removeNetwork.waitForNonExistence(timeout: 5))
        networkName.typeText("Lab, East")
        let optionsSheet = settings.sheets.firstMatch
        XCTAssertEqual(optionsSheet.descendants(matching: .any).matching(identifier: "connection-options-title").firstMatch.label, "Connection options for Office")
        try checkListHeading("add-on-demand-network", title: "Wi-Fi networks", in: app)
        let optionsPanel = XCTAttachment(screenshot: optionsSheet.screenshot())
        optionsPanel.name = "Connection options for Office"
        optionsPanel.lifetime = .keepAlways
        add(optionsPanel)
        app.buttons["Save"].click()
        XCTAssertTrue(ethernet.waitForNonExistence(timeout: 5))
        configure.click()
        XCTAssertTrue(ethernet.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: try XCTUnwrap(ethernet.value)), updated)
        revealNetworkName()
        XCTAssertEqual(networkName.value as? String, "Lab, East")
        XCTAssertEqual(mode.value as? String, "Only these networks")
        selectMode("All except these networks")
        app.buttons["Save"].click()
        XCTAssertTrue(ethernet.waitForNonExistence(timeout: 5))
        configure.click()
        revealNetworkName()
        XCTAssertEqual(mode.value as? String, "All except these networks")
        XCTAssertEqual(networkName.value as? String, "Lab, East")
        removeNetwork.click()
        XCTAssertTrue(app.staticTexts["Lab, East"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(networkName.value as? String, "Lab, East")
        removeNetwork.click()
        let identified = app.buttons["remove-on-demand-network-confirm"].firstMatch
        let dialog = app.sheets.containing(.staticText, identifier: "Lab, East")
        let confirmRemoval = identified.exists ? identified : dialog.buttons["Delete"].firstMatch
        XCTAssertTrue(confirmRemoval.waitForExistence(timeout: 5))
        confirmRemoval.click()
        XCTAssertTrue(networkName.waitForNonExistence(timeout: 5))
        app.buttons["Cancel"].click()

        settings.buttons["manage-profiles"].click()
        let removalList = app.descendants(matching: .any).matching(identifier: "profile-removal-list").firstMatch
        let home = removalList.staticTexts["Home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.click()
        app.buttons["Remove…"].click()
        XCTAssertTrue(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Cancel"].click()
        XCTAssertTrue(home.exists)
        app.buttons["Close"].click()

        settings.buttons["import-configurations"].click()
        let cancelPanel = app.sheets.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancelPanel.waitForExistence(timeout: 5))
        cancelPanel.click()
        XCTAssertFalse(settings.buttons["view-log"].isEnabled)
        XCTAssertTrue(settings.staticTexts["Simulated connections do not write to the activity log."].exists ||
                      settings.staticTexts["view-log-detail"].exists)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
    }

    func testRestoredWindowKeepsTunnelControlsClearOfArtwork() throws {
        continueAfterFailure = false
        let app = try application()
        addTeardownBlock { app.terminate() }
        let screen = try XCTUnwrap(NSScreen.main?.frame)
        for restoredWidth in [410, 900] {
            let frame = "20 60 \(restoredWidth) 500 \(Int(screen.minX)) \(Int(screen.minY)) \(Int(screen.width)) \(Int(screen.height)) "
            app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                   "-NSWindow Frame ManageTunnelsWindow", frame]
            app.launch()
            let window = app.windows.firstMatch
            let name = window.staticTexts["tunnel-hero-name"].firstMatch
            let activate = window.buttons["Activate"].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 10))
            XCTAssertTrue(activate.waitForExistence(timeout: 5))
            let bounds = window.frame
            XCTAssertEqual(bounds.width, CGFloat(max(620, restoredWidth)), accuracy: 2)
            XCTAssertTrue(bounds.contains(name.frame))
            XCTAssertTrue(bounds.contains(activate.frame))
            XCTAssertLessThan(name.frame.maxY, activate.frame.minY)
            XCTAssertTrue(activate.isHittable)

            // The dragon is decorative and intentionally absent from VoiceOver. Sample the
            // burgundy banner between the title and button, where only artwork can be white.
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: window.screenshot().pngRepresentation))
            let scale = CGFloat(bitmap.pixelsWide) / bounds.width
            let scanY = (name.frame.maxY + activate.frame.minY) / 2 - bounds.minY
            let y = Int(scanY * CGFloat(bitmap.pixelsHigh) / bounds.height)
            var background: [Int] = []
            var white: [Int] = []
            for x in Int((name.frame.minX - bounds.minX) * scale)..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.15 && color.redComponent > 2 * color.greenComponent &&
                    color.redComponent > 2 * color.blueComponent {
                    background.append(x)
                } else if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.80 {
                    white.append(x)
                }
            }
            let left = try XCTUnwrap(background.first)
            let right = try XCTUnwrap(background.last)
            let logo = white.filter { left < $0 && $0 < right }
            if restoredWidth == 410 {
                XCTAssertTrue(logo.isEmpty, "Compact header should omit the decorative dragon")
            } else {
                let logoLeft = CGFloat(try XCTUnwrap(logo.first)) / scale + bounds.minX
                XCTAssertGreaterThan(logoLeft, max(name.frame.maxX, activate.frame.maxX))
                XCTAssertGreaterThan(CGFloat(logo.count) / scale, 10, "Expected visible dragon artwork")
            }
            activate.click()
            let active = window.buttons["Deactivate"].firstMatch
            XCTAssertTrue(active.waitForExistence(timeout: 5))
            XCTAssertEqual(active.value as? String, "Active")
            let status = XCTAttachment(screenshot: window.screenshot())
            status.name = restoredWidth == 410 ? "WireGuard compact active window" : "WireGuard active window"
            status.lifetime = .keepAlways
            add(status)
            app.terminate()
        }
    }
    #endif

    #if os(iOS)
    func testSettingsRowsClearTheNavigationControls() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        addTeardownBlock { app.terminate() }
        let tools = app.buttons["Tunnel tools"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 10))
        tools.tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let table = app.tables["settings-sections"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        let done = app.buttons["settings-done"].firstMatch
        XCTAssertTrue(done.isHittable)
        XCTAssertEqual(table.cells.count, 4)
        for row in table.cells.allElementsBoundByIndex {
            XCTAssertFalse(row.frame.intersects(done.frame), "Settings row overlaps Done")
        }
        let export = table.buttons["export-tunnels"].firstMatch
        XCTAssertTrue(export.isHittable)
        let log = table.buttons["view-log"].firstMatch
        XCTAssertTrue(log.exists)
        XCTAssertFalse(log.isEnabled)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Settings safe area"
        attachment.lifetime = .keepAlways
        add(attachment)
        export.tap()
        for format in ["ZIP archive", "Tar archive", "Tar archive (gzip)", "Tar archive (bzip2)", "Tar archive (XZ)", "Tar archive (Zstandard)"] {
            XCTAssertTrue(app.buttons[format].firstMatch.waitForExistence(timeout: 3), format)
        }
        app.buttons["Tar archive (gzip)"].firstMatch.tap()
        // A fresh guest starts the Files service and its providers on demand.
        // Verify its actual export and dismissal controls before returning to Settings.
        let save = app.buttons["Save"].firstMatch
        let dismiss = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Close"])).firstMatch
        let pickerReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            save.exists && save.isHittable && dismiss.exists && dismiss.isHittable
        }, object: nil)
        if XCTWaiter.wait(for: [pickerReady], timeout: 90) != .completed {
            let labels = app.buttons.allElementsBoundByIndex.filter { $0.isHittable }.map(\.label)
            XCTFail("Files export controls did not become available. Visible buttons: \(labels)")
            return
        }
        XCTContext.runActivity(named: "Dismiss Files using its \(dismiss.label) button") { _ in dismiss.tap() }
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
        done.tap()
        XCTAssertTrue(table.waitForNonExistence(timeout: 5))
    }
    #endif

    func testCreateRotateActivateAndDelete() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { app.terminate() }
        #if os(iOS)
        // First-boot system prompts can take keyboard focus. Preserve only the
        // system alert title when a test fails; the editor contains a private key.
        addTeardownBlock {
            guard let result = self.testRun, result.totalFailureCount > 0 else { return }
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for alert in springboard.alerts.allElementsBoundByIndex {
                print("SpringBoard alert during UI test: " + alert.label)
            }
        }
        #endif
        let add = app.buttons["Add a tunnel"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.pressControl()
        let name = app.textFields["configuration-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.pressControl()
        name.typeText("Qualification")
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        XCTAssertEqual(name.value as? String, "Qualification")
        app.buttons["Save"].pressControl()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10), "Saving should dismiss the editor")
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let activate = app.buttons["Activate"]
        let savedProfile = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND (label == %@ OR value == %@)",
            "tunnel-hero-name", "Qualification", "Qualification"
        )).firstMatch
        if !savedProfile.waitForExistence(timeout: 3) {
            app.descendants(matching: .any).matching(identifier: "profile-Qualification").firstMatch.pressControl()
        }
        XCTAssertTrue(savedProfile.waitForExistence(timeout: 5))
        XCTAssertTrue(activate.wait(for: \.isHittable, toEqual: true, timeout: 5))
        activate.pressControl()
        let deactivate = app.buttons["Deactivate"]
        XCTAssertTrue(deactivate.waitForExistence(timeout: 5))
        XCTAssertEqual(deactivate.value as? String, "Active")
        XCTAssertFalse(activate.exists)
        XCTAssertTrue(app.staticTexts["Preview · Simulated VPN"].firstMatch.exists)
        #if os(iOS)
        let activeScreen = XCTAttachment(screenshot: app.screenshot())
        activeScreen.name = "Active mobile preview"
        activeScreen.lifetime = .keepAlways
        self.add(activeScreen)
        #endif
        deactivate.pressControl()
        XCTAssertTrue(activate.waitForExistence(timeout: 5))
        XCTAssertEqual(activate.value as? String, "Inactive")
        let remove = app.buttons["remove-profile"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.pressControl()
        let confirmation = app.buttons.matching(identifier: "confirm-remove-profile").firstMatch
        // AppKit may expose the native alert button using its title alone.
        if confirmation.waitForExistence(timeout: 2) {
            confirmation.pressControl()
        } else {
            let nativeButton = app.sheets.buttons["Delete"].firstMatch
            XCTAssertTrue(nativeButton.waitForExistence(timeout: 5))
            nativeButton.pressControl()
        }
        let removed = app.descendants(matching: .any).matching(identifier: "profile-Qualification").firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertTrue(removed.waitForNonExistence(timeout: 5))
    }
}


private extension XCUIElement {
    func pressControl() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}
