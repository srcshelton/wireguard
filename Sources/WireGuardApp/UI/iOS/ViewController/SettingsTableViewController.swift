// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Combine
import UIKit
import os.log

class SettingsTableViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let footer = UIView()

    enum SettingsFields {
        case iosAppVersion
        case goBackendVersion
        case exportArchive
        case viewLog

        var localizedUIString: String {
            switch self {
            case .iosAppVersion: return tr("settingsVersionKeyWireGuardForIOS")
            case .goBackendVersion: return tr("settingsVersionKeyWireGuardGoBackend")
            case .exportArchive: return tr("settingsArchiveExportButton")
            case .viewLog: return tr("settingsViewLogButtonTitle")
            }
        }
    }

    let settingsFieldsBySection: [[SettingsFields]] = [
        [.iosAppVersion, .goBackendVersion],
        [.exportArchive],
        [.viewLog]
    ]

    private let activityLog = ActivityLogAvailability()
    private var logSubscription: AnyCancellable?
    private var exportFolder: URL?
    let tunnelsManager: TunnelsManager?

    init(tunnelsManager: TunnelsManager?) {
        self.tunnelsManager = tunnelsManager
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("settingsViewTitle")
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(doneTapped))

        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "settings-done"

        view.backgroundColor = .systemGroupedBackground
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        // The system may put navigation controls on either side of this sheet.
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        tableView.dataSource = self
        tableView.accessibilityIdentifier = "settings-sections"
        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.allowsSelection = false

        tableView.register(KeyValueCell.self)
        tableView.register(ButtonCell.self)

        let logo = UIImageView(image: UIImage(named: "wireguard.pdf"))
        logo.contentMode = .scaleAspectFit
        logo.isAccessibilityElement = false
        logo.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(logo)
        NSLayoutConstraint.activate([
            logo.leadingAnchor.constraint(equalTo: footer.layoutMarginsGuide.leadingAnchor),
            logo.trailingAnchor.constraint(equalTo: footer.layoutMarginsGuide.trailingAnchor),
            logo.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -16),
            logo.heightAnchor.constraint(equalToConstant: 60)
        ])
        tableView.tableFooterView = footer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let lastSection = settingsFieldsBySection.count - 1
        let rowsEnd = tableView.rect(forSection: lastSection).maxY
        let visibleHeight = tableView.bounds.height - tableView.adjustedContentInset.top - tableView.adjustedContentInset.bottom
        let size = CGSize(width: tableView.bounds.width, height: max(92, visibleHeight - rowsEnd))
        if footer.frame.size != size {
            footer.frame.size = size
            tableView.tableFooterView = footer
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        activityLog.start(url: FileManager.logFileURL)
        logSubscription = activityLog.$hasEntries.sink { [weak self] available in
            guard let self else { return }
            for path in tableView.indexPathsForVisibleRows ?? [] where settingsFieldsBySection[path.section][path.row] == .viewLog {
                (tableView.cellForRow(at: path) as? ButtonCell)?.button.isEnabled = available
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        logSubscription = nil
        activityLog.stop()
    }

    @objc func doneTapped() {
        dismiss(animated: true, completion: nil)
    }

    private func exportConfigurations(format: TunnelArchiveFormat) {
        let export = { [weak self] in
            guard let self = self else { return }
            guard let tunnelsManager = self.tunnelsManager else { return }
            guard self.exportFolder == nil else { return }
            guard let tunnelConfigurations = try? tunnelsManager.configurationsForExport() else {
                ErrorPresenter.showErrorAlert(error: TunnelsManagerError.configurationUnavailable, from: self)
                return
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                       attributes: [.protectionKey: FileProtectionType.complete, .posixPermissions: 0o700])
            } catch {
                ErrorPresenter.showErrorAlert(error: ZipArchiveError.cantOpenOutputZipFileForWriting, from: self)
                return
            }
            self.exportFolder = directory
            let destinationURL = directory.appendingPathComponent("wireguard-export." + format.filenameExtension)
            TunnelArchiveExporter.exportConfigFiles(tunnelConfigurations: tunnelConfigurations, to: destinationURL, format: format) { [weak self] error in
                guard let self else { try? FileManager.default.removeItem(at: directory); return }
                if let error = error {
                    self.finishExport()
                    ErrorPresenter.showErrorAlert(error: error, from: self)
                    return
                }

                guard self.viewIfLoaded?.window != nil, self.presentedViewController == nil else {
                    self.finishExport()
                    return
                }
                let fileExportVC = UIDocumentPickerViewController(forExporting: [destinationURL], asCopy: true)
                fileExportVC.delegate = self
                fileExportVC.presentationController?.delegate = self
                self.present(fileExportVC, animated: true, completion: nil)
            }
        }
        if TunnelsManager.isPreview { export() }
        else { PrivateDataConfirmation.confirmAccess(to: tr("iosExportPrivateData"), export) }
    }

    private func finishExport() {
        if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
        exportFolder = nil
    }

    deinit { finishExport() }

    func presentLogView() {
        guard activityLog.refresh() else { return }
        let logVC = LogViewController()
        navigationController?.pushViewController(logVC, animated: true)

    }
}

extension SettingsTableViewController: UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        return settingsFieldsBySection.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return settingsFieldsBySection[section].count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0:
            return tr("settingsSectionTitleAbout")
        case 1:
            return tr("settingsSectionTitleExportConfigurations")
        case 2:
            return tr("settingsSectionTitleTunnelLog")
        default:
            return nil
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let field = settingsFieldsBySection[indexPath.section][indexPath.row]
        if field == .iosAppVersion || field == .goBackendVersion {
            let cell: KeyValueCell = tableView.dequeueReusableCell(for: indexPath)
            cell.copyableGesture = false
            cell.key = field.localizedUIString
            if field == .iosAppVersion {
                var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown version"
                if let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    appVersion += " (\(appBuild))"
                }
                cell.value = appVersion
            } else if field == .goBackendVersion {
                cell.value = WIREGUARD_GO_VERSION
            }
            return cell
        } else if field == .exportArchive {
            let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
            cell.buttonText = field.localizedUIString
            cell.button.accessibilityIdentifier = "export-tunnels"
            cell.button.menu = UIMenu(title: tr("archiveFormat"), children: TunnelArchiveFormat.allCases.map { format in
                UIAction(title: format.displayName) { [weak self] _ in self?.exportConfigurations(format: format) }
            })
            cell.button.showsMenuAsPrimaryAction = true
            return cell
        } else if field == .viewLog {
            let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
            cell.buttonText = field.localizedUIString
            cell.button.isEnabled = activityLog.hasEntries
            cell.button.accessibilityIdentifier = "view-log"
            cell.onTapped = { [weak self] in
                self?.presentLogView()
            }
            return cell
        }
        fatalError()
    }
}

extension SettingsTableViewController: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finishExport() }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finishExport() }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finishExport() }
}
