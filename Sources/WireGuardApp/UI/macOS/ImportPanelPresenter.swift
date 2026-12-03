// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Cocoa
import UniformTypeIdentifiers

class ImportPanelPresenter {
    static func presentImportPanel(tunnelsManager: TunnelsManager, sourceVC: NSViewController?) {
        guard let window = sourceVC?.view.window else { return }
        let openPanel = NSOpenPanel()
        openPanel.prompt = tr("macSheetButtonImport")
        openPanel.allowedContentTypes = TunnelArchiveFormat.importTypes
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
            let formats = ArchivePanelFormats(panel: panel)
            panel.prompt = tr("macSheetButtonExportZip")
            panel.nameFieldLabel = tr("macNameFieldExportZip")
            panel.nameFieldStringValue = "wireguard-export"
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                guard let configurations = try? manager.configurationsForExport() else {
                    ErrorPresenter.showErrorAlert(error: TunnelsManagerError.configurationUnavailable, from: presenter)
                    return
                }
                TunnelArchiveExporter.exportConfigFiles(tunnelConfigurations: configurations, to: url, format: formats.selected) { error in
                    if let error { ErrorPresenter.showErrorAlert(error: error, from: presenter) }
                }
            }
        }
        if TunnelsManager.isPreview { showPanel() }
        else { PrivateDataConfirmation.confirmAccess(to: tr("macExportPrivateData"), showPanel) }
    }
}


private final class ArchivePanelFormats: NSObject, NSOpenSavePanelDelegate {
    private let panel: NSSavePanel
    private let formats = TunnelArchiveFormat.allCases
    private var popup: NSPopUpButton?

    init(panel: NSSavePanel) {
        self.panel = panel
        super.init()
        panel.delegate = self
        panel.canSelectHiddenExtension = true
        if #available(macOS 15.0, *) {
            panel.allowedContentTypes = formats.map(\.saveType)
            panel.showsContentTypes = true
        } else {
            let menu = NSPopUpButton()
            menu.addItems(withTitles: formats.map(\.displayName))
            menu.target = self
            menu.action = #selector(formatChanged)
            menu.setAccessibilityLabel(tr("archiveFormat"))
            popup = menu
            let row = NSStackView(views: [NSTextField(labelWithString: tr("archiveFormat")), menu])
            row.edgeInsets = NSEdgeInsets(top: 4, left: 16, bottom: 8, right: 16)
            row.frame.size = row.fittingSize
            panel.accessoryView = row
            formatChanged()
        }
    }

    var selected: TunnelArchiveFormat {
        if #available(macOS 15.0, *) {
            return formats.first { $0.saveType == panel.currentContentType } ?? .zip
        }
        return formats[popup?.indexOfSelectedItem ?? 0]
    }

    @objc private func formatChanged() {
        panel.allowedContentTypes = [selected.saveType]
    }

    @available(macOS 15.0, *)
    func panel(_ sender: Any, displayNameFor type: UTType) -> String? {
        formats.first { $0.saveType == type }?.displayName
    }
}
