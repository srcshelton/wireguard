// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import UIKit
import Combine

/// Scene-owned selection and system presentations for the shared tunnel browser.
final class MobileTunnelActions: NSObject, ObservableObject {
    let manager: TunnelsManager
    weak var host: UIViewController?
    private(set) weak var lastInspected: TunnelContainer?
    @Published var selection: TunnelContainer? {
        didSet { if let selection { lastInspected = selection } }
    }
    @Published private(set) var exporting = false
    private var exportFolder: URL?

    init(manager: TunnelsManager) {
        self.manager = manager
        super.init()
        manager.activationDelegate = self
    }

    private var presenter: UIViewController? {
        var controller = host
        while let next = controller?.presentedViewController, !next.isBeingDismissed { controller = next }
        return controller
    }

    func showLog() {
        let log = LogViewController()
        log.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(closeLog))
        host?.present(UINavigationController(rootViewController: log), animated: true)
    }

    @objc private func closeLog() { host?.dismiss(animated: true) }

    func scanCode() {
        let scanner = QRScanViewController()
        scanner.delegate = self
        host?.present(UINavigationController(rootViewController: scanner), animated: true)
    }

    func importFiles(_ urls: [URL], cleanupInbox: Bool = false) {
        TunnelImporter.importFromFile(urls: urls, into: manager, sourceVC: presenter, errorPresenterType: ErrorPresenter.self) {
            guard cleanupInbox, let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Inbox") else { return }
            for url in urls where url.deletingLastPathComponent().standardizedFileURL.path == inbox.standardizedFileURL.path {
                _ = FileManager.deleteFile(at: url)
            }
        }
    }

    func exportArchive(_ format: TunnelArchiveFormat) {
        if TunnelsManager.isPreview {
            prepareExport(format)
        } else {
            PrivateDataConfirmation.confirmAccess(to: tr("iosExportPrivateData")) { [weak self] in self?.prepareExport(format) }
        }
    }

    private func prepareExport(_ format: TunnelArchiveFormat) {
        guard !exporting, let host, host.presentedViewController == nil else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configurations: [TunnelConfiguration]
        do {
            configurations = try manager.configurationsForExport()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                   attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: 0o700])
        } catch {
            ErrorPresenter.showErrorAlert(error: (error as? WireGuardAppError) ?? ZipArchiveError.cantOpenOutputZipFileForWriting, from: host)
            return
        }
        exportFolder = directory
        exporting = true
        let url = directory.appendingPathComponent("wireguard-export." + format.filenameExtension)
        TunnelArchiveExporter.exportConfigFiles(tunnelConfigurations: configurations, to: url, format: format) { [weak self] error in
            guard let self else { try? FileManager.default.removeItem(at: directory); return }
            guard let host = self.host, host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { finishExport(); return }
            if let error {
                finishExport()
                ErrorPresenter.showErrorAlert(error: error, from: host)
                return
            }
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            picker.presentationController?.delegate = self
            host.present(picker, animated: true)
        }
    }

    private func finishExport() {
        if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
        exportFolder = nil
        exporting = false
    }

    deinit { if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) } }
}

extension MobileTunnelActions: TunnelsManagerActivationDelegate {
    func tunnelActivationAttemptFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationAttemptError) {
        ErrorPresenter.showErrorAlert(error: error, from: presenter)
    }
    func tunnelActivationFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationError) {
        ErrorPresenter.showErrorAlert(error: error, from: presenter)
    }
    func tunnelActivationAttemptSucceeded(tunnel: TunnelContainer) {}
    func tunnelActivationSucceeded(tunnel: TunnelContainer) {}
}

extension MobileTunnelActions: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finishExport() }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finishExport() }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finishExport() }
}

extension MobileTunnelActions: QRScanViewControllerDelegate {
    func addScannedQRCode(tunnelConfiguration: TunnelConfiguration, qrScanViewController: QRScanViewController, completionHandler: (() -> Void)?) {
        manager.add(tunnelConfiguration: tunnelConfiguration) { [weak self] result in
            switch result {
            case .success(let tunnel):
                self?.selection = tunnel
                completionHandler?()
            case .failure(let error):
                ErrorPresenter.showErrorAlert(error: error, from: qrScanViewController, onDismissal: completionHandler)
            }
        }
    }
}
