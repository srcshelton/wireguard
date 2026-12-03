// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import UIKit

final class LogViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let emptyState = UILabel()
    private let helper = LogViewHelper(logFilePath: FileManager.logFileURL?.path)
    private var entries = [LogViewHelper.LogEntry]()
    private var timer: Timer?
    private var fetching = false
    private var clearing = false
    private lazy var share = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(shareTapped))
    private lazy var clear = UIBarButtonItem(image: UIImage(systemName: "trash"), style: .plain, target: self, action: #selector(clearTapped))

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("logViewTitle")
        view.backgroundColor = .systemGroupedBackground
        share.accessibilityLabel = tr("activityLogShare")
        share.accessibilityIdentifier = "log-share"
        clear.accessibilityLabel = tr("activityLogClear")
        clear.accessibilityIdentifier = "log-clear"
        navigationItem.rightBarButtonItems = [share, clear]
        share.isEnabled = false
        clear.isEnabled = false
        table.accessibilityIdentifier = "activity-log-list"
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 68
        table.dataSource = self
        table.delegate = self
        table.allowsSelection = false
        table.register(UITableViewCell.self, forCellReuseIdentifier: "entry")
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        emptyState.text = helper == nil ? tr("activityLogUnavailable") : tr("activityLogEmpty") + "\n" + tr("activityLogWaiting")
        emptyState.textAlignment = .center
        emptyState.numberOfLines = 0
        emptyState.font = .preferredFont(forTextStyle: .body)
        emptyState.adjustsFontForContentSizeCategory = true
        emptyState.textColor = .secondaryLabel
        emptyState.accessibilityIdentifier = "log-empty"
        if helper == nil { table.backgroundView = emptyState }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard helper != nil else { return }
        updateEntries()
        self.timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.updateEntries() }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        timer?.invalidate()
        timer = nil
    }

    private func updateEntries() {
        guard let helper, !fetching else { return }
        fetching = true
        helper.fetch { [weak self] snapshot in
            guard let self else { return }
            fetching = false
            guard let snapshot else { return }
            let follow = entries.isEmpty || table.indexPathsForVisibleRows?.last?.row == entries.count - 1
            entries = snapshot
            table.reloadData()
            table.backgroundView = entries.isEmpty ? emptyState : nil
            clear.isEnabled = !clearing && !entries.isEmpty
            share.isEnabled = !entries.isEmpty
            if follow, !entries.isEmpty { table.scrollToRow(at: IndexPath(row: entries.count - 1, section: 0), at: .bottom, animated: false) }
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { entries.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: indexPath)
        let entry = entries[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = entry.message
        content.secondaryText = entry.timestamp
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        cell.contentConfiguration = content
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = indexPath.row.isMultiple(of: 2) ? .secondarySystemGroupedBackground : .tertiarySystemGroupedBackground
        cell.backgroundConfiguration = background
        cell.selectionStyle = .none
        cell.accessibilityLabel = entry.text()
        return cell
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let text = entries[indexPath.row].text()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIAction(title: tr("activityLogCopyEntry"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = text
            }])
        }
    }

    @objc private func clearTapped() {
        let alert = UIAlertController(title: tr("activityLogClearTitle"), message: tr("activityLogClearMessage"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: tr("actionCancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: tr("activityLogClearConfirm"), style: .destructive) { [weak self] _ in
            guard let self, let helper, !clearing else { return }
            clearing = true
            clear.isEnabled = false
            share.isEnabled = false
            helper.clear { [weak self] success in
                guard let self else { return }
                clearing = false
                if !success {
                    ErrorPresenter.showErrorAlert(title: tr("activityLogClearFailed"), message: "", from: self)
                    clear.isEnabled = !entries.isEmpty
                    share.isEnabled = !entries.isEmpty
                }
                updateEntries()
            }
        })
        present(alert, animated: true)
    }

    @objc private func shareTapped() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let target = folder.appendingPathComponent("wireguard-log.txt")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let written: Bool
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                       attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
                written = Logger.global?.writeLog(to: target.path) == true
            } catch { written = false }
            DispatchQueue.main.async { [weak self] in
                guard let self, viewIfLoaded?.window != nil, presentedViewController == nil, written else {
                    try? FileManager.default.removeItem(at: folder)
                    if !written, let self {
                        ErrorPresenter.showErrorAlert(title: tr("alertUnableToWriteLogTitle"), message: tr("alertUnableToWriteLogMessage"), from: self)
                    }
                    return
                }
                let controller = UIActivityViewController(activityItems: [target], applicationActivities: nil)
                controller.popoverPresentationController?.barButtonItem = share
                controller.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: folder) }
                present(controller, animated: true)
            }
        }
    }
}
