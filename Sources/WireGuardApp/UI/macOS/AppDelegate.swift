// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Cocoa
import SwiftUI
import ServiceManagement

@main
class AppDelegate: NSObject, NSApplicationDelegate {

    var tunnelsManager: TunnelsManager?
    var tunnelsTracker: TunnelsTracker?
    var statusItemController: StatusItemController?

    private var aboutWindow: NSPanel?
    private let activityLog = ActivityLogAvailability()
    var manageTunnelsWindowObject: NSWindow?
    var onAppDeactivation: (() -> Void)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // To workaround a possible AppKit bug that causes the main menu to become unresponsive sometimes
        // (especially when launched through Xcode) if we call setActivationPolicy(.regular) in
        // in applicationDidFinishLaunching, we set it to .prohibited here.
        // Setting it to .regular would fix that problem too, but at this point, we don't know
        // whether the app was launched at login or not, so we're not sure whether we should
        // show the app icon in the dock or not.
        NSApp.setActivationPolicy(.prohibited)
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        Logger.configureGlobal(tagged: "APP", withFilePath: FileManager.logFileURL?.path)
        registerLoginItem(shouldLaunchAtLogin: true)

        var isLaunchedAtLogin = false
        if let appleEvent = NSAppleEventManager.shared().currentAppleEvent {
            isLaunchedAtLogin = LaunchedAtLoginDetector.isLaunchedAtLogin(openAppleEvent: appleEvent)
        }

        NSApp.mainMenu = MainMenu()
        setDockIconAndMainMenuVisibility(isVisible: !isLaunchedAtLogin)

        TunnelsManager.create { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .failure(let error):
                ErrorPresenter.showErrorAlert(error: error, from: nil)
            case .success(let tunnelsManager):
                let statusMenu = StatusMenu(tunnelsManager: tunnelsManager)
                statusMenu.windowDelegate = self

                let statusItemController = StatusItemController()
                statusItemController.statusItem.menu = statusMenu

                let tunnelsTracker = TunnelsTracker(tunnelsManager: tunnelsManager)
                tunnelsTracker.statusMenu = statusMenu
                tunnelsTracker.statusItemController = statusItemController

                self.tunnelsManager = tunnelsManager
                self.tunnelsTracker = tunnelsTracker
                self.statusItemController = statusItemController

                if !isLaunchedAtLogin {
                    self.showManageTunnelsWindow(completion: nil)
                }
            }
        }
    }

    @objc func confirmAndQuit() {
        let window = NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.canBecomeKey && $0.isVisible }
        if let sheet = window?.attachedSheet ?? (window?.sheetParent != nil ? window : nil) {
            sheet.makeKeyAndOrderFront(nil)
            return
        }
        let active = tunnelsTracker?.currentTunnel
        let hasConnection = active?.status == .active || active?.status == .activating
        guard window != nil || hasConnection else { NSApp.terminate(nil); return }
        let alert = NSAlert()
        alert.messageText = tr("macQuitConfirmationTitle")
        if TunnelsManager.isPreview {
            alert.informativeText = tr("macQuitPreviewDetail")
        } else if hasConnection, let active {
            alert.informativeText = tr(format: "macQuitConnectedDetail", active.name)
        }
        alert.addButton(withTitle: tr("actionCancel"))
        alert.addButton(withTitle: tr("macConfirmAndQuitAlertQuitWireGuard"))
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertSecondButtonReturn { NSApp.terminate(nil) }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    @objc func quit() {
        if let manageWindow = manageTunnelsWindowObject, manageWindow.attachedSheet != nil {
            NSApp.activate(ignoringOtherApps: true)
            manageWindow.orderFront(self)
            return
        }
        registerLoginItem(shouldLaunchAtLogin: false)
        guard let currentTunnel = tunnelsTracker?.currentTunnel, currentTunnel.status == .active || currentTunnel.status == .activating else {
            NSApp.terminate(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = tr("macAppExitingWithActiveTunnelMessage")
        alert.informativeText = tr("macAppExitingWithActiveTunnelInfo")
        NSApp.activate(ignoringOtherApps: true)
        if let manageWindow = manageTunnelsWindowObject {
            manageWindow.orderFront(self)
            alert.beginSheetModal(for: manageWindow) { _ in
                NSApp.terminate(nil)
            }
        } else {
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let currentTunnel = tunnelsTracker?.currentTunnel, currentTunnel.status == .active || currentTunnel.status == .activating else {
            return .terminateNow
        }
        guard let appleEvent = NSAppleEventManager.shared().currentAppleEvent else {
            return .terminateNow
        }
        guard MacAppStoreUpdateDetector.isUpdatingFromMacAppStore(quitAppleEvent: appleEvent) else {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.messageText = tr("macAppStoreUpdatingAlertMessage")
        if currentTunnel.isActivateOnDemandEnabled {
            alert.informativeText = tr(format: "macAppStoreUpdatingAlertInfoWithOnDemand (%@)", currentTunnel.name)
        } else {
            alert.informativeText = tr(format: "macAppStoreUpdatingAlertInfoWithoutOnDemand (%@)", currentTunnel.name)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let manageWindow = manageTunnelsWindowObject {
            alert.beginSheetModal(for: manageWindow) { _ in }
        } else {
            alert.runModal()
        }
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ application: NSApplication) -> Bool {
        // An interactive launch keeps its Dock icon and menu bar for reopening a window.
        false
    }

    private func setDockIconAndMainMenuVisibility(isVisible: Bool, completion: (() -> Void)? = nil) {
        let currentActivationPolicy = NSApp.activationPolicy()
        let newActivationPolicy: NSApplication.ActivationPolicy = isVisible ? .regular : .accessory
        guard currentActivationPolicy != newActivationPolicy else {
            if newActivationPolicy == .regular {
                NSApp.activate(ignoringOtherApps: true)
            }
            completion?()
            return
        }
        if newActivationPolicy == .regular && NSApp.isActive {
            // To workaround a possible AppKit bug that causes the main menu to become unresponsive,
            // we should deactivate the app first and then set the activation policy.
            // NSApp.deactivate() doesn't always deactivate the app, so we instead use
            // setActivationPolicy(.prohibited).
            onAppDeactivation = {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                completion?()
            }
            NSApp.setActivationPolicy(.prohibited)
        } else {
            NSApp.setActivationPolicy(newActivationPolicy)
            if newActivationPolicy == .regular {
                NSApp.activate(ignoringOtherApps: true)
            }
            completion?()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        onAppDeactivation?()
        onAppDeactivation = nil
    }
}

extension AppDelegate {
    @objc func aboutClicked() {
        if aboutWindow == nil {
            let window = NSPanel(contentViewController: NSHostingController(rootView: MacAbout()))
            window.title = tr("macMenuAbout")
            window.identifier = NSUserInterfaceItemIdentifier("wireguard-about")
            window.styleMask = [.titled, .closable, .utilityWindow]
            window.isExcludedFromWindowsMenu = true
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false
            window.center()
            aboutWindow = window
        }
        setDockIconAndMainMenuVisibility(isVisible: true) { [weak self] in
            self?.aboutWindow?.makeKeyAndOrderFront(nil)
        }
    }
}

extension AppDelegate: StatusMenuWindowDelegate {
    private var canPresentProfileCommand: Bool {
        tunnelsManager != nil && NSApp.keyWindow?.sheetParent == nil &&
            NSApp.keyWindow?.attachedSheet == nil && manageTunnelsWindowObject?.attachedSheet == nil
    }

    private func withToolPresenter(_ perform: @escaping (TunnelBrowserHostingController, TunnelsManager) -> Void) {
        guard canPresentProfileCommand, let manager = tunnelsManager else { return }
        showManageTunnelsWindow { window in
            guard let browser = window?.contentViewController as? TunnelBrowserHostingController else { return }
            perform(browser, manager)
        }
    }

    @objc func handleAddEmptyTunnelAction() {
        withToolPresenter { browser, _ in browser.handleAddEmptyTunnelAction() }
    }

    @objc func importProfiles() {
        withToolPresenter { presenter, manager in
            ImportPanelPresenter.presentImportPanel(tunnelsManager: manager, sourceVC: presenter)
        }
    }

    @objc func importOfficialProfiles() {
        withToolPresenter { presenter, manager in
            guard let window = presenter.view.window else { return }
            let alert = NSAlert()
            alert.messageText = tr("officialImportTitle")
            alert.informativeText = tr("officialImportMac")
            alert.addButton(withTitle: tr("officialImportChoose"))
            alert.addButton(withTitle: tr("actionCancel"))
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    ImportPanelPresenter.presentImportPanel(tunnelsManager: manager, sourceVC: presenter)
                }
            }
        }
    }

    @objc func exportProfiles() {
        withToolPresenter { presenter, manager in
            ConfigurationExportPresenter.present(manager: manager, from: presenter)
        }
    }

    @objc func viewLog() {
        withToolPresenter { [weak self] presenter, _ in
            guard self?.activityLog.refresh() == true else { return }
            let log = LogViewController()
            guard log.logViewHelper != nil else {
                ErrorPresenter.showErrorAlert(title: tr("macSettingsLogUnavailable"), message: tr("macSettingsLogUnavailableHint"), from: presenter)
                return
            }
            presenter.presentAsSheet(log)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag { return true }
        openTunnelsWindow()
        return false
    }

    @objc func openTunnelsWindow() {
        manageTunnelsWindowObject?.deminiaturize(nil)
        showManageTunnelsWindow(completion: nil)
    }

    func showManageTunnelsWindow(completion: ((NSWindow?) -> Void)?) {
        guard let tunnelsManager = tunnelsManager else {
            completion?(nil)
            return
        }
        if manageTunnelsWindowObject == nil {
            let browser = TunnelBrowser(manager: tunnelsManager, activityLog: activityLog) { [weak self] in
                self?.viewLog()
            }
            let window = NSWindow(contentViewController: TunnelBrowserHostingController(rootView: browser))
            window.delegate = self
            window.title = tr("tunnelsListTitle")
            window.styleMask.insert(.fullSizeContentView)
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            let minimum = NSSize(width: 620, height: 400)
            window.contentMinSize = minimum
            window.setContentSize(NSSize(width: 960, height: 640))
            window.setFrameAutosaveName(NSWindow.FrameAutosaveName("ManageTunnelsWindow")) // Auto-save window position and size
            // Restore the saved position while retiring undersized frames saved by older builds.
            let restored = window.contentRect(forFrameRect: window.frame).size
            if restored.width < minimum.width || restored.height < minimum.height {
                window.setContentSize(NSSize(width: max(minimum.width, restored.width), height: max(minimum.height, restored.height)))
            }
            manageTunnelsWindowObject = window
            window.isReleasedWhenClosed = false
        }
        setDockIconAndMainMenuVisibility(isVisible: true) { [weak manageTunnelsWindowObject] in
            manageTunnelsWindowObject?.makeKeyAndOrderFront(self)
            completion?(manageTunnelsWindowObject)
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === manageTunnelsWindowObject else { return }
        if window.occlusionState.contains(.visible) { activityLog.start(url: FileManager.logFileURL) }
        else { activityLog.stop() }
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === manageTunnelsWindowObject { activityLog.stop() }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openTunnelsWindow):
            return tunnelsManager != nil
        case #selector(handleAddEmptyTunnelAction), #selector(importProfiles), #selector(importOfficialProfiles):
            return canPresentProfileCommand
        case #selector(exportProfiles):
            return canPresentProfileCommand && tunnelsManager?.tunnels.contains(where: \.isTunnelAvailableToUser) == true
        default:
            return true
        }
    }
}

@discardableResult
func registerLoginItem(shouldLaunchAtLogin: Bool) -> Bool {
    guard !TunnelsManager.isPreview else { return false }
    let appId = Bundle.main.bundleIdentifier!
    let helperBundleId = "\(appId).login-item-helper"
    return SMLoginItemSetEnabled(helperBundleId as CFString, shouldLaunchAtLogin)
}
