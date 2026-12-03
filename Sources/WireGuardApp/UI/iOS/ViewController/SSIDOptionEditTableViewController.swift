// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import UIKit
import SystemConfiguration.CaptiveNetwork
import NetworkExtension

protocol SSIDOptionEditTableViewControllerDelegate: AnyObject {
    func ssidOptionSaved(option: ActivateOnDemandViewModel.OnDemandSSIDOption, ssids: [String])
}

class SSIDOptionEditTableViewController: UITableViewController {
    private enum Section {
        case ssidOption
        case selectedSSIDs
    }

    weak var delegate: SSIDOptionEditTableViewControllerDelegate?

    private var sections = [Section]()
    private var offeredSSID: String?

    let ssidOptionFields: [ActivateOnDemandViewModel.OnDemandSSIDOption] = [
        .anySSID,
        .onlySpecificSSIDs,
        .exceptSpecificSSIDs
    ]

    var selectedOption: ActivateOnDemandViewModel.OnDemandSSIDOption
    var selectedSSIDs: [String]
    var connectedSSID: String?

    init(option: ActivateOnDemandViewModel.OnDemandSSIDOption, ssids: [String]) {
        selectedOption = option
        selectedSSIDs = ssids.filter { !$0.isEmpty }
        super.init(style: .grouped)
        loadSections()

        getConnectedSSID { [weak self] ssid in
            guard let self = self else { return }
            self.connectedSSID = ssid
            self.updateCurrentSSIDEntry()
        }
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("tunnelOnDemandSSIDViewTitle")

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension

        tableView.register(CheckmarkCell.self)
        tableView.register(EditableTextCell.self)
        tableView.register(TextCell.self)
        tableView.register(ButtonCell.self)
        tableView.estimatedSectionHeaderHeight = 44
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .onDrag
    }

    func loadSections() {
        sections.removeAll()
        sections.append(.ssidOption)
        if selectedOption != .anySSID {
            sections.append(.selectedSSIDs)
        }
    }

    private var selectedRowCount: Int { max(selectedSSIDs.count, 1) }

    private func updateCurrentSSIDEntry() {
        let next = connectedSSID.flatMap { $0.isEmpty || selectedSSIDs.contains($0) ? nil : $0 }
        guard offeredSSID != next else { return }
        let previous = offeredSSID
        offeredSSID = next
        guard isViewLoaded, let section = sections.firstIndex(of: .selectedSSIDs) else { return }
        let path = IndexPath(row: selectedRowCount, section: section)
        if previous == nil { tableView.insertRows(at: [path], with: .automatic) }
        else if next == nil { tableView.deleteRows(at: [path], with: .automatic) }
        else { tableView.reconfigureRows(at: [path]) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        delegate?.ssidOptionSaved(option: selectedOption, ssids: selectedSSIDs.filter { !$0.isEmpty })
    }
}

extension SSIDOptionEditTableViewController {
    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .ssidOption:
            return ssidOptionFields.count
        case .selectedSSIDs:
            return selectedRowCount + (offeredSSID == nil ? 0 : 1)
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section] {
        case .ssidOption:
            return ssidOptionCell(for: tableView, at: indexPath)
        case .selectedSSIDs:
            if indexPath.row == selectedRowCount, let offeredSSID {
                let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
                cell.buttonText = tr(format: "tunnelOnDemandAddMessageAddConnectedSSID (%@)", offeredSSID)
                cell.button.accessibilityIdentifier = "on-demand-add-connected-network"
                cell.onTapped = { [weak self] in
                    guard let self, let ssid = self.offeredSSID else { return }
                    self.addSSID(ssid)
                }
                return cell
            }
            if !selectedSSIDs.isEmpty {
                return selectedSSIDCell(for: tableView, at: indexPath)
            } else {
                return noSSIDsCell(for: tableView, at: indexPath)
            }
        }
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        switch sections[indexPath.section] {
        case .ssidOption:
            return false
        case .selectedSSIDs:
            return selectedSSIDs.indices.contains(indexPath.row) && !selectedSSIDs[indexPath.row].isEmpty
        }
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        return self.tableView(tableView, canEditRowAt: indexPath) ? .delete : .none
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections[section] == .selectedSSIDs else { return nil }
        return ListSectionActionHeader(title: tr("tunnelOnDemandSectionTitleSelectedSSIDs"), symbol: "plus.circle",
                                       actionLabel: tr("tunnelOnDemandAddMessageAddNewSSID"), identifier: "on-demand-add-network") { [weak self] _ in
            self?.addSSID("")
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
        case .ssidOption:
            return nil
        case .selectedSSIDs:
            return tr("tunnelOnDemandSectionTitleSelectedSSIDs")
        }
    }

    private func ssidOptionCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let field = ssidOptionFields[indexPath.row]
        let cell: CheckmarkCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = field.localizedUIString
        cell.isChecked = selectedOption == field
        cell.isEditing = false
        return cell
    }

    private func noSSIDsCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let cell: TextCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = tr("tunnelOnDemandNoSSIDs")
        cell.setTextColor(.secondaryLabel)
        cell.setTextAlignment(.center)
        return cell
    }

    private func selectedSSIDCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        let cell: EditableTextCell = tableView.dequeueReusableCell(for: indexPath)
        let name = selectedSSIDs[indexPath.row]
        if cell.message != name { cell.message = name }
        cell.placeholder = tr("tunnelOnDemandSSIDTextFieldPlaceholder")
        cell.isEditing = !name.isEmpty
        cell.onValueBeingEdited = { [weak self, weak cell] text in
            guard let self = self, let cell = cell else { return }
            guard let path = self.tableView.indexPath(for: cell) else { return }
            let wasEmpty = self.selectedSSIDs[path.row].isEmpty
            let otherBlank = self.selectedSSIDs.firstIndex(of: "")
            self.selectedSSIDs[path.row] = text
            if wasEmpty != text.isEmpty {
                if text.isEmpty, let otherBlank, otherBlank != path.row {
                    self.selectedSSIDs.remove(at: otherBlank)
                    self.tableView.deleteRows(at: [IndexPath(row: otherBlank, section: path.section)], with: .none)
                }
                if let current = self.tableView.indexPath(for: cell) {
                    self.tableView.reconfigureRows(at: [current])
                }
            }
            self.updateCurrentSSIDEntry()
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, self.tableView(tableView, canEditRowAt: indexPath) else { return }
        selectedSSIDs.remove(at: indexPath.row)
        if selectedSSIDs.isEmpty {
            tableView.reloadRows(at: [indexPath], with: .automatic)
        } else {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
        updateCurrentSSIDEntry()
    }

    private func addSSID(_ ssid: String) {
        guard let section = sections.firstIndex(of: .selectedSSIDs) else { return }
        if ssid.isEmpty, let blank = selectedSSIDs.firstIndex(of: "") {
            focusSSID(at: IndexPath(row: blank, section: section))
            return
        }
        let path = IndexPath(row: selectedSSIDs.count, section: section)
        selectedSSIDs.append(ssid)
        if selectedSSIDs.count == 1 {
            tableView.reloadRows(at: [path], with: .automatic)
        } else {
            tableView.insertRows(at: [path], with: .automatic)
        }
        updateCurrentSSIDEntry()
        if ssid.isEmpty { focusSSID(at: path) }
    }

    private func focusSSID(at path: IndexPath) {
        tableView.scrollToRow(at: path, at: .none, animated: false)
        tableView.layoutIfNeeded()
        (tableView.cellForRow(at: path) as? EditableTextCell)?.beginEditing()
    }

    private func getConnectedSSID(completionHandler: @escaping (String?) -> Void) {
        #if targetEnvironment(simulator)
        completionHandler("Simulator Wi-Fi")
        #else
        NEHotspotNetwork.fetchCurrent { hotspotNetwork in
            completionHandler(hotspotNetwork?.ssid)
        }
        #endif
    }
}

extension SSIDOptionEditTableViewController {
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        switch sections[indexPath.section] {
        case .ssidOption:
            return indexPath
        case .selectedSSIDs:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch sections[indexPath.section] {
        case .ssidOption:
            let previousOption = selectedOption
            selectedOption = ssidOptionFields[indexPath.row]
            guard previousOption != selectedOption else {
                tableView.deselectRow(at: indexPath, animated: true)
                return
            }
            loadSections()
            if previousOption == .anySSID {
                let indexSet = IndexSet(integer: 1)
                tableView.insertSections(indexSet, with: .fade)
            }
            if selectedOption == .anySSID {
                let indexSet = IndexSet(integer: 1)
                tableView.deleteSections(indexSet, with: .fade)
            }
            tableView.reloadSections(IndexSet(integer: indexPath.section), with: .none)
        case .selectedSSIDs:
            assertionFailure()
        }
    }
}
