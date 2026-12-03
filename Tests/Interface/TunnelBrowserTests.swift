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
        let tunnelMenu = app.menuBars.menuBarItems["Tunnel"]
        tunnelMenu.click()
        let commands = tunnelMenu.menuItems.allElementsBoundByIndex.map(\.title).filter { !$0.isEmpty }
        XCTAssertEqual(commands, ["Add…", "Edit…", "Remove…", "Activate"])
        tunnelMenu.menuItems["Activate"].click()
        XCTAssertTrue(app.buttons["Deactivate"].waitForExistence(timeout: 5))
        tunnelMenu.click()
        let deactivate = tunnelMenu.menuItems["Deactivate"]
        XCTAssertTrue(deactivate.isEnabled)
        let menu = tunnelMenu.menus.firstMatch
        if menu.exists && !menu.frame.isEmpty {
            let attachment = XCTAttachment(screenshot: menu.screenshot())
            attachment.name = "Active tunnel menu"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        deactivate.click()
        XCTAssertTrue(app.buttons["Activate"].waitForExistence(timeout: 5))
        tunnelMenu.click()
        app.menuItems["Edit…"].firstMatch.click()
        let field = app.textFields["configuration-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Home")
        app.buttons["Cancel"].click()
        tunnelMenu.click()
        tunnelMenu.menuItems["Remove…"].click()
        let cancel = app.sheets.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
        XCTAssertEqual(name.value as? String, "Home")
    }

    func testSidebarLogAndBulkProfileCommands() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["WIREGUARD_ISOLATED_UI_TEST_LOG"] = "1"
        app.launch()
        addTeardownBlock { app.terminate() }
        let log = app.buttons["view-log"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        XCTAssertTrue(log.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        log.click()
        let logSheet = app.sheets.firstMatch
        XCTAssertTrue(logSheet.buttons["Save…"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        let clear = logSheet.buttons["log-clear"].firstMatch
        XCTAssertTrue(clear.isEnabled)
        clear.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(logSheet.buttons["log-share"].isEnabled)
        clear.click()
        app.windows.buttons["Clear logs"].firstMatch.click()
        XCTAssertTrue(logSheet.staticTexts["log-empty"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(logSheet.buttons["log-share"].isEnabled)
        logSheet.buttons["Close"].click()
        func profile(_ name: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "profile-" + name).firstMatch
        }
        let home = profile("Home")
        let office = profile("Office")
        XCTAssertTrue(home.exists)
        XCTAssertGreaterThan(log.frame.minY, home.frame.maxY)
        let appMenu = app.menuBars.menuBarItems["WireGuard"]
        appMenu.click()
        XCTAssertFalse(appMenu.menuItems["Settings…"].exists)
        app.typeKey(.escape, modifierFlags: [])

        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textFields["configuration-name"].waitForExistence(timeout: 5))
        app.windows.buttons["editor-cancel"].firstMatch.click()
        home.click()
        XCUIElement.perform(withKeyModifiers: .shift) { profile("Studio").click() }
        XCTAssertTrue(app.staticTexts["3 profiles selected"].waitForExistence(timeout: 5))
        profile("Travel").click()
        home.click()
        let selectedHome = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND value == %@",
                                                                "tunnel-hero-name", "Home")).firstMatch
        XCTAssertTrue(selectedHome.waitForExistence(timeout: 5))
        XCUIElement.perform(withKeyModifiers: .command) { office.click() }
        XCTAssertTrue(app.staticTexts["2 profiles selected"].waitForExistence(timeout: 5))
        let menu = app.menuBars.menuBarItems["Tunnel"]
        menu.click()
        XCTAssertFalse(menu.menuItems["Edit…"].isEnabled)
        XCTAssertFalse(menu.menuItems["Activate"].isEnabled)
        let removeItem = menu.menuItems["Remove…"]
        XCTAssertTrue(removeItem.isEnabled)
        removeItem.click()
        let names = app.windows.staticTexts["Home, Office"].firstMatch
        XCTAssertTrue(names.waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(names.waitForNonExistence(timeout: 5))
        XCTAssertTrue(home.exists && office.exists)

        app.buttons["remove-profile"].firstMatch.click()
        XCTAssertTrue(names.waitForExistence(timeout: 8))
        let confirmation = app.sheets.buttons["Remove"].firstMatch
        XCTAssertTrue(confirmation.wait(for: \.isHittable, toEqual: true, timeout: 5))
        confirmation.click()
        XCTAssertTrue(home.waitForNonExistence(timeout: 5))
        XCTAssertFalse(office.exists)
        XCTAssertTrue(profile("Studio").exists)

        app.typeKey("o", modifierFlags: .command)
        let cancel = app.sheets.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.click()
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
            app.activate()
            activate.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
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
    func testBrowserAboutAndArchiveExport() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        addTeardownBlock { app.terminate() }
        let actions = app.buttons["browser-actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        app.buttons["About WireGuard"].firstMatch.tap()
        let done = app.buttons["about-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        for title in ["WireGuard for iOS", "WireGuard Go Backend"] {
            let row = app.staticTexts[title].firstMatch
            XCTAssertTrue(row.exists)
            XCTAssertFalse(row.frame.intersects(done.frame))
        }
        let about = XCTAttachment(screenshot: app.screenshot())
        about.name = "Mobile About"
        about.lifetime = .keepAlways
        add(about)
        done.tap()
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 5))
        actions.tap()
        app.buttons["Export Tunnels…"].firstMatch.tap()
        app.buttons["Tar archive (gzip)"].firstMatch.tap()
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
        XCTAssertTrue(actions.wait(for: \.isHittable, toEqual: true, timeout: 8))
    }
    #endif

    func testBrowsingAnotherProfilePreservesTheActiveConnection() throws {
        continueAfterFailure = false
        let app = try application()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        app.launch()
        addTeardownBlock { app.terminate() }

        func inspect(_ profile: String) {
            let row = app.descendants(matching: .any).matching(identifier: "profile-" + profile).firstMatch
            #if os(iOS)
            if !row.wait(for: \.isHittable, toEqual: true, timeout: 2) {
                let navigation = app.buttons.matching(NSPredicate(
                    format: "identifier == %@ OR label IN[c] %@", "BackButton", ["Tunnels", "Back", "Show Sidebar", "Toggle Sidebar"]
                )).allElementsBoundByIndex.first(where: \.isHittable)
                if let navigation { navigation.tap() } else {
                    let window = app.windows.firstMatch
                    let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.48))
                    edge.press(forDuration: 0.12, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.48)))
                }
            }
            #endif
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
            row.pressControl()
            let hero = app.staticTexts.matching(NSPredicate(format:
                "identifier == %@ AND (label == %@ OR value == %@)", "tunnel-hero-name", profile, profile)).firstMatch
            XCTAssertTrue(hero.waitForExistence(timeout: 5))
        }

        func control(active: Bool) -> XCUIElement {
            #if os(iOS)
            let element = app.switches["connection-active"].firstMatch
            let expectedValue = active ? "1" : "0"
            #else
            let element = app.buttons[active ? "Deactivate" : "Activate"].firstMatch
            let expectedValue = active ? "Active" : "Inactive"
            #endif
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5))
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expectedValue), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 5), .completed)
            return element
        }

        inspect("Travel")
        control(active: false).pressControl()
        _ = control(active: true)
        inspect("Office")
        _ = control(active: false)
        if #available(macOS 14, iOS 17, *) {
            try app.performAccessibilityAudit(for: [.elementDetection, .hitRegion])
        }
        inspect("Travel")
        control(active: true).pressControl()
        _ = control(active: false)
    }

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
        #if os(macOS)
        name.enterDraftName("Qualification", in: app)
        #else
        name.tap()
        name.typeText("Qualification")
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
        XCTAssertEqual(name.value as? String, "Qualification")
        app.buttons["editor-save"].pressControl()
        if !name.waitForNonExistence(timeout: 10) {
            let validation = app.staticTexts["configuration-error"].firstMatch
            XCTFail(validation.exists ? validation.label : "Saving should dismiss the editor")
        }
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let savedProfile = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND (label == %@ OR value == %@)",
            "tunnel-hero-name", "Qualification", "Qualification"
        )).firstMatch
        if !savedProfile.waitForExistence(timeout: 3) {
            app.descendants(matching: .any).matching(identifier: "profile-Qualification").firstMatch.pressControl()
        }
        XCTAssertTrue(savedProfile.waitForExistence(timeout: 5))
        #if os(iOS)
        let active = app.switches["connection-active"].firstMatch
        XCTAssertTrue(active.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(active.value as? String, "0")
        active.tap()
        let connected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: active)
        XCTAssertEqual(XCTWaiter.wait(for: [connected], timeout: 5), .completed)
        let publicKey = app.descendants(matching: .any).matching(identifier: "public-key-value").firstMatch
        XCTAssertTrue(publicKey.waitForExistence(timeout: 5))
        // The Duo can report the application frame on a different display after rotation.
        // The key and its containing scroll view share the inspector's coordinate space.
        let inspector = app.scrollViews.containing(.any, identifier: "public-key-value").firstMatch
        XCTAssertTrue(inspector.exists)
        XCTAssertTrue(inspector.frame.contains(publicKey.frame), "Public key \(publicKey.frame) outside inspector \(inspector.frame)")
        XCTAssertEqual(publicKey.label.count, 44)
        XCTAssertTrue(app.buttons["copy-public-key"].exists)
        active.tap()
        let disconnected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: active)
        XCTAssertEqual(XCTWaiter.wait(for: [disconnected], timeout: 5), .completed)
        #else
        let activate = app.buttons["Activate"]
        XCTAssertTrue(activate.wait(for: \.isHittable, toEqual: true, timeout: 5))
        activate.pressControl()
        let deactivate = app.buttons["Deactivate"]
        XCTAssertTrue(deactivate.waitForExistence(timeout: 5))
        XCTAssertEqual(deactivate.value as? String, "Active")
        XCTAssertFalse(activate.exists)
        XCTAssertTrue(app.staticTexts["Preview · Simulated VPN"].firstMatch.exists)
        deactivate.pressControl()
        XCTAssertTrue(activate.waitForExistence(timeout: 5))
        XCTAssertEqual(activate.value as? String, "Inactive")
        #endif
        let remove = app.buttons["remove-profile"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.pressControl()
        let confirmation = app.buttons.matching(identifier: "confirm-remove-profile").firstMatch
        // AppKit may expose the native alert button using its title alone.
        if confirmation.waitForExistence(timeout: 2) {
            confirmation.pressControl()
        } else {
            #if os(macOS)
            let nativeButton = app.sheets.buttons["Remove"].firstMatch
            #else
            let nativeButton = app.sheets.buttons["Delete"].firstMatch
            #endif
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

#if os(macOS)
extension XCUIElement {
    func enterDraftName(_ value: String, in app: XCUIApplication) {
        // AppKit exposes the sheet before its text field can accept keyboard input.
        app.activate()
        XCTAssertTrue(wait(for: \.isHittable, toEqual: true, timeout: 8))
        coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        typeText(value)
        XCTAssertEqual(self.value as? String, value)
    }
}
#endif
