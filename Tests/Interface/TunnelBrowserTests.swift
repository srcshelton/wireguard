// SPDX-License-Identifier: MIT
import XCTest

final class TunnelBrowserTests: XCTestCase {
    func testCreateRotateActivateAndDelete() throws {
        continueAfterFailure = false
        #if os(macOS)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #if TEST_LEGACY_PREVIEW
        let product = ".build/apple/legacy-preview/WireGuard.app"
        #else
        let product = ".build/apple/preview/WireGuard.app"
        #endif
        let app = XCUIApplication(url: root.appendingPathComponent(product))
        #else
        let app = XCUIApplication(bundleIdentifier: "org.example.wireguard.preview")
        #endif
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
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        let activate = app.buttons["Activate"]
        if !activate.waitForExistence(timeout: 3) {
            app.descendants(matching: .any).matching(identifier: "profile-Qualification").firstMatch.pressControl()
        }
        XCTAssertTrue(activate.waitForExistence(timeout: 5))
        activate.pressControl()
        XCTAssertTrue(app.staticTexts["Active"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Preview · Simulated VPN"].firstMatch.exists)
        app.buttons["Deactivate"].pressControl()
        XCTAssertTrue(app.staticTexts["Inactive"].waitForExistence(timeout: 5))
        let actions = app.descendants(matching: .any).matching(identifier: "tunnel-actions").firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.pressControl()
        #if os(macOS)
        app.menuItems["Delete"].firstMatch.pressControl()
        #else
        app.buttons["Delete"].firstMatch.pressControl()
        #endif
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
