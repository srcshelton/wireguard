// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Cocoa
import UniformTypeIdentifiers

class ImportPanelPresenter {
    static func presentImportPanel(tunnelsManager: TunnelsManager, sourceVC: NSViewController?) {
        guard let window = sourceVC?.view.window else { return }
        let openPanel = NSOpenPanel()
        openPanel.prompt = tr("macSheetButtonImport")
        openPanel.allowedContentTypes = [UTType(filenameExtension: "conf"), .zip].compactMap { $0 }
        openPanel.allowsMultipleSelection = true
        openPanel.beginSheetModal(for: window) { [weak tunnelsManager] response in
            guard let tunnelsManager = tunnelsManager else { return }
            guard response == .OK else { return }
            TunnelImporter.importFromFile(urls: openPanel.urls, into: tunnelsManager, sourceVC: sourceVC, errorPresenterType: ErrorPresenter.self)
        }
    }
}

enum ConfigurationExportPresenter {
    static func present(manager: TunnelsManager, from presenter: NSViewController) {
        let showPanel = { [weak presenter] in
            guard let presenter, let window = presenter.view.window, window.attachedSheet == nil else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.zip]
            panel.prompt = tr("macSheetButtonExportZip")
            panel.nameFieldLabel = tr("macNameFieldExportZip")
            panel.nameFieldStringValue = "wireguard-export.zip"
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                guard let configurations = try? manager.configurationsForExport() else {
                    ErrorPresenter.showErrorAlert(error: TunnelsManagerError.configurationUnavailable, from: presenter)
                    return
                }
                ZipExporter.exportConfigFiles(tunnelConfigurations: configurations, to: url) { error in
                    if let error { ErrorPresenter.showErrorAlert(error: error, from: presenter) }
                }
            }
        }
        if TunnelsManager.isPreview { showPanel() }
        else { PrivateDataConfirmation.confirmAccess(to: tr("macExportPrivateData"), showPanel) }
    }
}
