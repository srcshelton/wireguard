// SPDX-License-Identifier: MIT
// Copyright © 2018 WireGuard LLC. All Rights Reserved.

import Cocoa

// swiftlint:disable colon

class MainMenu: NSMenu {
    private var checkingForUpdates = false

    init() {
        super.init(title: "")
        addSubmenu(createApplicationMenu())
        addSubmenu(createFileMenu())
        addSubmenu(createEditMenu())
        addSubmenu(createTunnelMenu())
        let windowMenu = createWindowMenu()
        addSubmenu(windowMenu)
        NSApp.windowsMenu = windowMenu
    }

    required init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func addSubmenu(_ menu: NSMenu) {
        let menuItem = self.addItem(withTitle: "", action: nil, keyEquivalent: "")
        self.setSubmenu(menu, for: menuItem)
    }

    private func createApplicationMenu() -> NSMenu {
        let menu = NSMenu()

        let aboutMenuItem = menu.addItem(withTitle: tr("macMenuAbout"),
            action: #selector(AppDelegate.aboutClicked), keyEquivalent: "")
        aboutMenuItem.target = NSApp.delegate
        let updateItem = menu.addItem(withTitle: tr("macMenuCheckUpdates"), action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self

        menu.addItem(NSMenuItem.separator())

        let hideMenuItem = menu.addItem(withTitle: tr("macMenuHideApp"),
                                        action: #selector(NSApplication.hide), keyEquivalent: "h")
        hideMenuItem.target = NSApp
        let hideOthersMenuItem = menu.addItem(withTitle: tr("macMenuHideOtherApps"),
                                              action: #selector(NSApplication.hideOtherApplications), keyEquivalent: "h")
        hideOthersMenuItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersMenuItem.target = NSApp
        let showAllMenuItem = menu.addItem(withTitle: tr("macMenuShowAllApps"),
            action: #selector(NSApplication.unhideAllApplications), keyEquivalent: "")
        showAllMenuItem.target = NSApp

        menu.addItem(NSMenuItem.separator())

        menu.addItem(withTitle: tr("macMenuQuit"),
            action: #selector(AppDelegate.confirmAndQuit), keyEquivalent: "q")

        return menu
    }

    @objc private func checkForUpdates(_ item: NSMenuItem) {
        #if WG_APP_STORE
        showAppStoreUpdates()
        #else
        if !TunnelsManager.isPreview, let receipt = Bundle.main.appStoreReceiptURL,
           FileManager.default.fileExists(atPath: receipt.path) {
            showAppStoreUpdates()
            return
        }
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        item.title = tr("macMenuCheckingUpdates")
        Task { @MainActor in
            defer {
                checkingForUpdates = false
                item.title = tr("macMenuCheckUpdates")
            }
            do {
                presentRelease(try await MacReleaseCheck.fetchLatest())
            } catch {
                let reason: String
                if let error = error as? MacReleaseCheck.GitHubError {
                    reason = tr(format: "macUpdateHTTPError", error.status)
                } else if error is URLError {
                    reason = error.localizedDescription
                } else {
                    reason = tr("macUpdateInvalidResponse")
                }
                updateAlert(title: tr("macUpdateCheckFailed"), message: reason)
            }
        }
        #endif
    }

    private func presentRelease(_ release: MacReleaseCheck.Release?) {
        guard let release else {
            updateAlert(title: tr("macUpdateUnpublishedTitle"), message: tr("macUpdateUnpublishedText"))
            return
        }
        let info = Bundle.main.infoDictionary ?? [:]
        let current = [info["CFBundleShortVersionString"], info["CFBundleVersion"]].compactMap { $0 as? String }.joined(separator: "-")
        let result = MacReleaseCheck.compare(release, installed: .init(current), commit: info["WGSourceRevision"] as? String,
                                             modified: info["WGSourceModified"] as? String)
        let message: String
        switch result {
        case .latestSource: message = tr("macUpdateSameSource")
        case .newerRelease: message = tr("macUpdateNewerRelease")
        case .newerLocalVersion: message = tr("macUpdateNewerLocal")
        case .differentSource: message = tr("macUpdateDifferentSource")
        case .unverifiedSource: message = tr("macUpdateUnverified")
        }
        let context = TunnelsManager.isPreview ? tr("macUpdatePreviewBuild") : tr("macUpdateDevelopmentBuild")
        let installed = tr(format: "macUpdateInstalledVersion", context, current)
        updateAlert(title: tr(format: "macUpdatePublishedTitle", release.version.tag), message: installed + "\n\n" + message,
                    action: tr("macUpdateViewRelease")) { NSWorkspace.shared.open(release.page) }
    }

    private func showAppStoreUpdates() {
        updateAlert(title: tr("macUpdateStoreTitle"), message: tr("macUpdateStoreText"), action: tr("macUpdateOpenStore")) {
            guard let store = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AppStore") else {
                self.updateAlert(title: tr("macUpdateCheckFailed"), message: tr("macUpdateStoreUnavailable"))
                return
            }
            NSWorkspace.shared.openApplication(at: store, configuration: .init()) { _, error in
                if let error {
                    DispatchQueue.main.async { self.updateAlert(title: tr("macUpdateCheckFailed"), message: error.localizedDescription) }
                }
            }
        }
    }

    private func updateAlert(title: String, message: String, action: String? = nil, perform: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: tr("actionOK"))
        if let action { alert.addButton(withTitle: action) }
        if alert.runModal() == .alertSecondButtonReturn { perform?() }
    }

    private func createFileMenu() -> NSMenu {
        let menu = NSMenu(title: tr("macMenuFile"))

        let importItem = menu.addItem(withTitle: tr("macMenuImportTunnels"),
                                      action: #selector(AppDelegate.importProfiles), keyEquivalent: "o")
        importItem.target = NSApp.delegate
        importItem.setCommandSymbol("square.and.arrow.down")
        let migrationItem = menu.addItem(withTitle: tr("officialImportMenu"),
                                         action: #selector(AppDelegate.importOfficialProfiles), keyEquivalent: "")
        migrationItem.target = NSApp.delegate
        let exportItem = menu.addItem(withTitle: tr("menuExportTunnels"),
                                      action: #selector(AppDelegate.exportProfiles), keyEquivalent: "")
        exportItem.target = NSApp.delegate
        exportItem.setCommandSymbol("square.and.arrow.up")

        menu.addItem(NSMenuItem.separator())

        menu.addItem(withTitle: tr("macLogButtonTitleClose"), action: #selector(NSWindow.performClose(_:)), keyEquivalent:"w")

        return menu
    }

    private func createEditMenu() -> NSMenu {
        let menu = NSMenu(title: tr("macMenuEdit"))

        menu.addItem(withTitle: "", action: #selector(UndoActionRespondable.undo(_:)), keyEquivalent:"z")
        menu.addItem(withTitle: "", action: #selector(UndoActionRespondable.redo(_:)), keyEquivalent:"Z")

        menu.addItem(NSMenuItem.separator())

        menu.addItem(withTitle: tr("macMenuCut"), action: #selector(NSText.cut(_:)), keyEquivalent:"x")
        menu.addItem(withTitle: tr("macMenuCopy"), action: #selector(NSText.copy(_:)), keyEquivalent:"c")
        menu.addItem(withTitle: tr("macMenuPaste"), action: #selector(NSText.paste(_:)), keyEquivalent:"v")

        menu.addItem(NSMenuItem.separator())

        menu.addItem(withTitle: tr("macMenuSelectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent:"a")

        return menu
    }

    private func createTunnelMenu() -> NSMenu {
        let menu = NSMenu(title: tr("macMenuTunnel"))

        let newItem = menu.addItem(withTitle: tr("menuAddProfile"), action: #selector(TunnelBrowserHostingController.handleAddEmptyTunnelAction), keyEquivalent: "n")
        newItem.setCommandSymbol("plus")

        let editItem = menu.addItem(withTitle: tr("macMenuEditTunnel"),
                                    action: #selector(TunnelBrowserHostingController.handleEditTunnelAction), keyEquivalent: "e")
        editItem.setCommandSymbol("pencil")
        let removeItem = menu.addItem(withTitle: tr("macSettingsRemoveButton"),
                                      action: #selector(TunnelBrowserHostingController.handleRemoveTunnelAction), keyEquivalent: "")
        removeItem.setCommandSymbol("trash")

        menu.addItem(NSMenuItem.separator())
        let toggleItem = menu.addItem(withTitle: tr("macToggleStatusButtonActivate"),
                                      action: #selector(TunnelBrowserHostingController.handleToggleActiveStatusAction), keyEquivalent: "t")
        toggleItem.setCommandSymbol("power")

        return menu
    }

    private func createWindowMenu() -> NSMenu {
        let menu = NSMenu(title: tr("macMenuWindow"))

        menu.addItem(withTitle: tr("macMenuManageTunnels"), action: #selector(AppDelegate.openTunnelsWindow), keyEquivalent: "").target = NSApp.delegate
        menu.addItem(NSMenuItem.separator())

        menu.addItem(withTitle: tr("macMenuMinimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent:"m")
        menu.addItem(withTitle: tr("macMenuZoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent:"")

        menu.addItem(NSMenuItem.separator())

        let fullScreenMenuItem = menu.addItem(withTitle: "", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent:"f")
        fullScreenMenuItem.keyEquivalentModifierMask = [.command, .control]

        return menu
    }
}

extension NSMenuItem {
    func setCommandSymbol(_ name: String) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }
    }
}

@objc protocol UndoActionRespondable {
    func undo(_ sender: AnyObject)
    func redo(_ sender: AnyObject)
}
