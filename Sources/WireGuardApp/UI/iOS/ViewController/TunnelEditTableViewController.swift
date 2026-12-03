// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import SwiftUI
import UIKit

protocol TunnelEditTableViewControllerDelegate: AnyObject {
    func tunnelSaved(tunnel: TunnelContainer)
    func tunnelEditingCancelled()
}

class TunnelEditTableViewController: UITableViewController {
    private enum Section {
        case interface
        case peer(_ peer: TunnelViewModel.PeerData)
        case peers
        case onDemand

        static func == (lhs: Section, rhs: Section) -> Bool {
            switch (lhs, rhs) {
            case (.interface, .interface),
                 (.peers, .peers),
                 (.onDemand, .onDemand):
                return true
            case let (.peer(peerA), .peer(peerB)):
                return peerA === peerB
            default:
                return false
            }
        }
    }

    weak var delegate: TunnelEditTableViewControllerDelegate?

    let interfaceFieldsBySection: [[TunnelViewModel.InterfaceField]] = [
        [.name],
        [.privateKey, .publicKey, .generateKeyPair],
        [.addresses, .listenPort, .mtu, .dns, .dnsMatchDomains]
    ]

    let peerFields: [TunnelViewModel.PeerField] = [
        .publicKey, .preSharedKey, .endpoint,
        .allowedIPs, .excludePrivateIPs, .persistentKeepAlive
    ]

    let onDemandFields: [ActivateOnDemandViewModel.OnDemandField] = [
        .nonWiFiInterface,
        .wiFiInterface,
        .ssid
    ]

    let tunnelsManager: TunnelsManager
    let tunnel: TunnelContainer?
    private let draft: ConfigurationEditorDraft
    private var tunnelViewModel: TunnelViewModel { draft.model }
    var onDemandViewModel: ActivateOnDemandViewModel
    private var sections = [Section]()

    // Use this initializer to edit an existing tunnel.
    init(tunnelsManager: TunnelsManager, tunnel: TunnelContainer) {
        self.tunnelsManager = tunnelsManager
        self.tunnel = tunnel
        draft = ConfigurationEditorDraft(tunnel.tunnelConfiguration)
        onDemandViewModel = ActivateOnDemandViewModel(tunnel: tunnel)
        super.init(style: .grouped)
        loadSections()
    }

    // Use this initializer to create a new tunnel.
    init(tunnelsManager: TunnelsManager) {
        self.tunnelsManager = tunnelsManager
        tunnel = nil
        draft = ConfigurationEditorDraft(nil)
        onDemandViewModel = ActivateOnDemandViewModel()
        super.init(style: .grouped)
        loadSections()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tunnel == nil ? tr("newTunnelViewTitle") : tr("editTunnelViewTitle")
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(saveTapped))
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 44

        tableView.register(TunnelEditKeyValueCell.self)
        tableView.register(TunnelEditEditableKeyValueCell.self)
        tableView.register(ButtonCell.self)
        tableView.register(SwitchCell.self)
        tableView.register(ChevronCell.self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private func loadSections() {
        sections.removeAll()
        interfaceFieldsBySection.forEach { _ in sections.append(.interface) }
        sections.append(.peers)
        draft.peerRows.forEach { sections.append(.peer($0)) }
        sections.append(.onDemand)
    }

    @objc func saveTapped() {
        tableView.endEditing(false)
        let tunnelSaveResult = tunnelViewModel.save()
        switch tunnelSaveResult {
        case .error(let errorMessage):
            let alertTitle = (tunnelViewModel.interfaceData.validatedConfiguration == nil || tunnelViewModel.interfaceData.validatedName == nil) ?
                tr("alertInvalidInterfaceTitle") : tr("alertInvalidPeerTitle")
            ErrorPresenter.showErrorAlert(title: alertTitle, message: errorMessage, from: self)
            tableView.reloadData() // Highlight erroring fields
        case .saved(let tunnelConfiguration):
            let onDemandOption = onDemandViewModel.toOnDemandOption()
            if let tunnel = tunnel {
                // We're modifying an existing tunnel
                tunnelsManager.modify(tunnel: tunnel, tunnelConfiguration: tunnelConfiguration, onDemandOption: onDemandOption) { [weak self] error in
                    if let error = error {
                        ErrorPresenter.showErrorAlert(error: error, from: self)
                    } else {
                        self?.dismiss(animated: true, completion: nil)
                        self?.delegate?.tunnelSaved(tunnel: tunnel)
                    }
                }
            } else {
                // We're adding a new tunnel
                tunnelsManager.add(tunnelConfiguration: tunnelConfiguration, onDemandOption: onDemandOption) { [weak self] result in
                    switch result {
                    case .failure(let error):
                        ErrorPresenter.showErrorAlert(error: error, from: self)
                    case .success(let tunnel):
                        self?.dismiss(animated: true, completion: nil)
                        self?.delegate?.tunnelSaved(tunnel: tunnel)
                    }
                }
            }
        }
    }

    @objc func cancelTapped() {
        dismiss(animated: true, completion: nil)
        delegate?.tunnelEditingCancelled()
    }
}

// MARK: UITableViewDataSource

extension TunnelEditTableViewController {
    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .interface:
            return interfaceFieldsBySection[section].count
        case .peer(let peerData):
            let peerFieldsToShow = peerData.shouldAllowExcludePrivateIPsControl ? peerFields : peerFields.filter { $0 != .excludePrivateIPs }
            return peerFieldsToShow.count
        case .peers:
            return 0
        case .onDemand:
            if onDemandViewModel.isWiFiInterfaceEnabled {
                return 3
            } else {
                return 2
            }
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
        case .interface:
            return section == 0 ? tr("tunnelSectionTitleInterface") : nil
        case .peers:
            return tr("browserPeers")
        case .peer:
            return tr(format: "editorPeerNumber", section - interfaceFieldsBySection.count)
        case .onDemand:
            return tr("tunnelSectionTitleOnDemand")
        }
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        switch sections[section] {
        case .peers:
            return ListSectionActionHeader(title: tr("browserPeers"), symbol: "plus.circle",
                                           actionLabel: tr("addPeerButtonTitle"), identifier: "tool-add-peer") { [weak self] _ in
                self?.addPeer()
            }
        case .peer(let peer):
            let number = section - interfaceFieldsBySection.count
            let title = tr(format: "editorPeerNumber", number)
            let header = ListSectionActionHeader(title: title, symbol: "minus.circle", actionLabel: tr("deletePeerButtonTitle"),
                                           identifier: "tool-remove-peer-\(number)", destructive: true) { [weak self, weak peer] button in
                guard let self, let peer else { return }
                self.confirmRemoval(of: peer, from: button)
            }
            header.isActionHidden = draft.isBlankPeer(peer)
            return header
        default:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if let list = editableList(at: indexPath) {
            let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = list.title
            cell.detailMessage = list.value
            cell.textLabel?.textColor = list.invalid ? .systemRed : .label
            return cell
        }
        switch sections[indexPath.section] {
        case .interface:
            return interfaceFieldCell(for: tableView, at: indexPath)
        case .peer(let peerData):
            return peerCell(for: tableView, at: indexPath, with: peerData)
        case .peers:
            preconditionFailure("The peers heading has no rows")
        case .onDemand:
            return onDemandCell(for: tableView, at: indexPath)
        }
    }

    private struct EditableList {
        let title: String
        let value: String
        let placeholder: String
        let invalid: Bool
        let update: (String) -> Void
    }

    private func editableList(at path: IndexPath) -> EditableList? {
        switch sections[path.section] {
        case .interface:
            let key = interfaceFieldsBySection[path.section][path.row]
            let example: String
            switch key {
            case .addresses: example = "192.0.2.2/32"
            case .dns: example = "192.0.2.53"
            case .dnsMatchDomains: example = "internal.example"
            default: return nil
            }
            let data = tunnelViewModel.interfaceData
            return EditableList(title: key.localizedUIString, value: data[key], placeholder: example,
                                invalid: data.fieldsWithError.contains(key)) { [tunnelViewModel] newValue in
                if key == .dns {
                    _ = tunnelViewModel.updateDNSServersInAllowedIPsIfRequired(oldDNSServers: data[key], newDNSServers: newValue)
                }
                data[key] = newValue
            }
        case .peer(let peer):
            // Allowed IPs precedes the optional Exclude private IPs switch.
            guard peerFields[path.row] == .allowedIPs else { return nil }
            return EditableList(title: TunnelViewModel.PeerField.allowedIPs.localizedUIString, value: peer[.allowedIPs],
                                placeholder: "192.0.2.0/24", invalid: peer.fieldsWithError.contains(.allowedIPs)) {
                self.draft.field(.allowedIPs, of: peer).wrappedValue = $0
            }
        default: return nil
        }
    }

    private func interfaceFieldCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let field = interfaceFieldsBySection[indexPath.section][indexPath.row]
        switch field {
        case .generateKeyPair:
            return generateKeyPairCell(for: tableView, at: indexPath, with: field)
        case .publicKey:
            return publicKeyCell(for: tableView, at: indexPath, with: field)
        default:
            return interfaceFieldKeyValueCell(for: tableView, at: indexPath, with: field)
        }
    }

    private func generateKeyPairCell(for tableView: UITableView, at indexPath: IndexPath, with field: TunnelViewModel.InterfaceField) -> UITableViewCell {
        let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
        cell.buttonText = field.localizedUIString
        cell.onTapped = { [weak self] in
            guard let self = self else { return }

            guard let key = PrivateKey.generate() else {
                ErrorPresenter.showErrorAlert(title: tr("keyGenerationFailed"), message: tr("randomSourceUnavailable"), from: self)
                return
            }
            self.tunnelViewModel.interfaceData[.privateKey] = key.base64Key
            if let privateKeyRow = self.interfaceFieldsBySection[indexPath.section].firstIndex(of: .privateKey),
                let publicKeyRow = self.interfaceFieldsBySection[indexPath.section].firstIndex(of: .publicKey) {
                let privateKeyIndex = IndexPath(row: privateKeyRow, section: indexPath.section)
                let publicKeyIndex = IndexPath(row: publicKeyRow, section: indexPath.section)
                self.tableView.reloadRows(at: [privateKeyIndex, publicKeyIndex], with: .fade)
            }
        }
        return cell
    }

    private func publicKeyCell(for tableView: UITableView, at indexPath: IndexPath, with field: TunnelViewModel.InterfaceField) -> UITableViewCell {
        let cell: TunnelEditKeyValueCell = tableView.dequeueReusableCell(for: indexPath)
        cell.key = field.localizedUIString
        cell.value = tunnelViewModel.interfaceData[field]
        return cell
    }

    private func interfaceFieldKeyValueCell(for tableView: UITableView, at indexPath: IndexPath, with field: TunnelViewModel.InterfaceField) -> UITableViewCell {
        let cell: TunnelEditEditableKeyValueCell = tableView.dequeueReusableCell(for: indexPath)
        cell.valueTextField.isSecureTextEntry = field == .privateKey
        cell.valueTextField.accessibilityIdentifier = field == .privateKey ? "tool-private-key" : nil
        cell.key = field.localizedUIString

        switch field {
        case .name, .privateKey:
            cell.placeholderText = tr("tunnelEditPlaceholderTextRequired")
            cell.keyboardType = .default
        case .listenPort, .mtu:
            cell.placeholderText = tr("tunnelEditPlaceholderTextAutomatic")
            cell.keyboardType = .numberPad
        case .publicKey, .generateKeyPair, .addresses, .dns, .dnsMatchDomains:
            preconditionFailure("Expected a scalar interface field")
        case .status, .toggleStatus:
            fatalError("Unexpected interface field")
        }

        cell.isValueValid = (!tunnelViewModel.interfaceData.fieldsWithError.contains(field))
        // Bind values to view model
        cell.value = tunnelViewModel.interfaceData[field]
        cell.onValueChanged = { [weak self] _, value in
            self?.tunnelViewModel.interfaceData[field] = value
        }
        // Compute public key live
        if field == .privateKey {
            cell.onValueBeingEdited = { [weak self] value in
                guard let self = self else { return }

                self.tunnelViewModel.interfaceData[.privateKey] = value
                if let row = self.interfaceFieldsBySection[indexPath.section].firstIndex(of: .publicKey) {
                    self.tableView.reloadRows(at: [IndexPath(row: row, section: indexPath.section)], with: .none)
                }
            }
        }
        return cell
    }

    private func peerCell(for tableView: UITableView, at indexPath: IndexPath, with peerData: TunnelViewModel.PeerData) -> UITableViewCell {
        let peerFieldsToShow = peerData.shouldAllowExcludePrivateIPsControl ? peerFields : peerFields.filter { $0 != .excludePrivateIPs }
        let field = peerFieldsToShow[indexPath.row]

        switch field {
        case .excludePrivateIPs:
            return excludePrivateIPsCell(for: tableView, at: indexPath, peerData: peerData, field: field)
        default:
            return peerFieldKeyValueCell(for: tableView, at: indexPath, peerData: peerData, field: field)
        }
    }

    private func confirmRemoval(of peer: TunnelViewModel.PeerData, from button: UIButton) {
        ConfirmationAlertPresenter.showConfirmationAlert(message: tr("deletePeerConfirmationAlertMessage"),
                                                         buttonTitle: tr("deletePeerConfirmationAlertButtonTitle"),
                                                         from: button, presentingVC: self) { [weak self] in
            guard let self else { return }
            self.tableView.endEditing(true)
            self.draft.remove(peer)
            self.loadSections()
            self.tableView.reloadData()
        }
    }

    private func excludePrivateIPsCell(for tableView: UITableView, at indexPath: IndexPath, peerData: TunnelViewModel.PeerData, field: TunnelViewModel.PeerField) -> UITableViewCell {
        let cell: SwitchCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = field.localizedUIString
        cell.isEnabled = peerData.shouldAllowExcludePrivateIPsControl
        cell.isOn = peerData.excludePrivateIPsValue
        cell.onSwitchToggled = { [weak self] isOn in
            guard let self = self else { return }
            peerData.excludePrivateIPsValueChanged(isOn: isOn, dnsServers: self.tunnelViewModel.interfaceData[.dns])
            if let row = self.peerFields.firstIndex(of: .allowedIPs) {
                self.tableView.reloadRows(at: [IndexPath(row: row, section: indexPath.section)], with: .none)
            }
        }
        return cell
    }

    private func peerFieldKeyValueCell(for tableView: UITableView, at indexPath: IndexPath, peerData: TunnelViewModel.PeerData, field: TunnelViewModel.PeerField) -> UITableViewCell {
        let cell: TunnelEditEditableKeyValueCell = tableView.dequeueReusableCell(for: indexPath)
        let number = indexPath.section - interfaceFieldsBySection.count
        cell.valueTextField.isSecureTextEntry = field == .preSharedKey
        switch field {
        case .publicKey: cell.valueTextField.accessibilityIdentifier = "tool-peer-public-key-\(number)"
        case .preSharedKey: cell.valueTextField.accessibilityIdentifier = "tool-peer-preshared-key-\(number)"
        default: cell.valueTextField.accessibilityIdentifier = nil
        }
        cell.key = field.localizedUIString

        switch field {
        case .publicKey:
            cell.placeholderText = tr("tunnelEditPlaceholderTextRequired")
            cell.keyboardType = .default
        case .preSharedKey, .endpoint:
            cell.placeholderText = tr("tunnelEditPlaceholderTextOptional")
            cell.keyboardType = .default
        case .allowedIPs:
            preconditionFailure("Expected a scalar peer field")
        case .persistentKeepAlive:
            cell.placeholderText = tr("tunnelEditPlaceholderTextOff")
            cell.keyboardType = .numberPad
        case .excludePrivateIPs, .deletePeer:
            cell.keyboardType = .default
        case .rxBytes, .txBytes, .lastHandshakeTime:
            fatalError()
        }

        cell.isValueValid = !peerData.fieldsWithError.contains(field)
        cell.value = peerData[field]

        cell.onValueBeingEdited = { [weak self] value in
            self?.setPeerField(field, of: peerData, to: value)
        }
        cell.onValueChanged = { [weak self] _, value in
            if peerData[field] != value { self?.setPeerField(field, of: peerData, to: value) }
        }

        return cell
    }

    private func setPeerField(_ field: TunnelViewModel.PeerField, of peer: TunnelViewModel.PeerData, to value: String) {
        let onlyPeer = tunnelViewModel.peersData.first
        let wasVisible = onlyPeer?.shouldAllowExcludePrivateIPsControl == true
        draft.field(field, of: peer).wrappedValue = value
        if let section = sections.firstIndex(where: { $0 == .peer(peer) }),
           let header = tableView.headerView(forSection: section) as? ListSectionActionHeader {
            header.isActionHidden = draft.isBlankPeer(peer)
        }
        // Populating or clearing an optional peer can change the single-peer routing switch.
        let remaining = tunnelViewModel.peersData.first
        let isVisible = remaining?.shouldAllowExcludePrivateIPsControl == true
        if isVisible != wasVisible, let changed = isVisible ? remaining : onlyPeer,
           let section = sections.firstIndex(where: { $0 == .peer(changed) }),
           let row = peerFields.firstIndex(of: .excludePrivateIPs) {
            let path = IndexPath(row: row, section: section)
            if isVisible { tableView.insertRows(at: [path], with: .none) }
            else { tableView.deleteRows(at: [path], with: .none) }
        }
    }

    private func addPeer() {
        tableView.endEditing(true)
        let peer = draft.addPeer()
        loadSections()
        tableView.reloadData()
        if let section = sections.firstIndex(where: { $0 == .peer(peer) }) {
            tableView.layoutIfNeeded()
            let path = IndexPath(row: 0, section: section)
            let firstRow = tableView.rectForRow(at: path)
            tableView.scrollRectToVisible(tableView.rectForHeader(inSection: section).union(firstRow), animated: false)
            tableView.layoutIfNeeded()
            (tableView.cellForRow(at: path) as? TunnelEditEditableKeyValueCell)?.valueTextField.becomeFirstResponder()
        }
    }

    private func onDemandCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let field = onDemandFields[indexPath.row]
        if indexPath.row < 2 {
            let cell: SwitchCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = field.localizedUIString
            cell.isOn = onDemandViewModel.isEnabled(field: field)
            cell.onSwitchToggled = { [weak self] isOn in
                guard let self = self else { return }
                self.onDemandViewModel.setEnabled(field: field, isEnabled: isOn)
                let section = self.sections.firstIndex { $0 == .onDemand }!
                let indexPath = IndexPath(row: 2, section: section)
                if field == .wiFiInterface {
                    if isOn {
                        tableView.insertRows(at: [indexPath], with: .fade)
                    } else {
                        tableView.deleteRows(at: [indexPath], with: .fade)
                    }
                }
            }
            return cell
        } else {
            let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = field.localizedUIString
            cell.detailMessage = onDemandViewModel.localizedSSIDDescription
            return cell
        }
    }
}

extension TunnelEditTableViewController {
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        if editableList(at: indexPath) != nil { return indexPath }
        if case .onDemand = sections[indexPath.section], indexPath.row == 2 {
            return indexPath
        } else {
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if let list = editableList(at: indexPath) {
            tableView.deselectRow(at: indexPath, animated: true)
            let binding = Binding(get: { self.editableList(at: indexPath)?.value ?? list.value }, set: list.update)
            let field = ConfigurationListField(list.title, value: binding, placeholder: list.placeholder, identifier: "tool-list-entry")
            let editor = UIHostingController(rootView: Form { field })
            editor.title = list.title
            navigationController?.pushViewController(editor, animated: true)
            return
        }
        switch sections[indexPath.section] {
        case .onDemand:
            assert(indexPath.row == 2)
            tableView.deselectRow(at: indexPath, animated: true)
            let ssidOptionVC = SSIDOptionEditTableViewController(option: onDemandViewModel.ssidOption, ssids: onDemandViewModel.selectedSSIDs)
            ssidOptionVC.delegate = self
            navigationController?.pushViewController(ssidOptionVC, animated: true)
        default:
            assertionFailure()
        }
    }
}

extension TunnelEditTableViewController: SSIDOptionEditTableViewControllerDelegate {
    func ssidOptionSaved(option: ActivateOnDemandViewModel.OnDemandSSIDOption, ssids: [String]) {
        onDemandViewModel.selectedSSIDs = ssids
        onDemandViewModel.ssidOption = option
        onDemandViewModel.fixSSIDOption()
        if let onDemandSection = sections.firstIndex(where: { $0 == .onDemand }) {
            if let ssidRowIndex = onDemandFields.firstIndex(of: .ssid) {
                let indexPath = IndexPath(row: ssidRowIndex, section: onDemandSection)
                tableView.reloadRows(at: [indexPath], with: .none)
            }
        }
    }
}
