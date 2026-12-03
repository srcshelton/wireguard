// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation

class TunnelImporter {
    static func importFromFile(urls: [URL], into tunnelsManager: TunnelsManager, sourceVC: AnyObject?, errorPresenterType: ErrorPresenterProtocol.Type, completionHandler: (() -> Void)? = nil) {
        guard !urls.isEmpty else {
            completionHandler?()
            return
        }
        let dispatchGroup = DispatchGroup()
        // Keep the picker order when two inputs contain the same profile name.
        var imported = Array(repeating: [TunnelConfiguration?](), count: urls.count)
        var lastFileImportErrorText: (title: String, message: String)?
        for (index, url) in urls.enumerated() {
            if TunnelArchiveFormat.matching(url) != nil {
                dispatchGroup.enter()
                TunnelArchiveImporter.importConfigFiles(from: url) { result in
                    switch result {
                    case .failure(let error):
                        if urls.count > 1 { imported[index] = [nil] }
                        lastFileImportErrorText = error.alertText
                    case .success(let archivedConfigs):
                        imported[index] = archivedConfigs
                    }
                    dispatchGroup.leave()
                }
            } else {
                dispatchGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Result { try ProfileConfigurationReader.read(from: url) }
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let profile):
                            imported[index] = [profile]
                        case .failure(let error):
                            let invalid = error as? ProfileConfigurationReader.ReadError == .invalidConfiguration
                            lastFileImportErrorText = invalid
                                ? (tr("alertBadConfigImportTitle"), tr(format: "alertBadConfigImportMessage (%@)", url.lastPathComponent))
                                : (tr("alertCantOpenInputConfFileTitle"), tr(format: "alertCantOpenInputConfFileMessage (%@)", url.lastPathComponent))
                            imported[index] = [nil]
                        }
                        dispatchGroup.leave()
                    }
                }
            }
        }
        dispatchGroup.notify(queue: .main) {
            let configs = imported.flatMap { $0 }
            tunnelsManager.addMultiple(tunnelConfigurations: configs.compactMap { $0 }) { numberSuccessful, lastAddError in
                if !configs.isEmpty && numberSuccessful == configs.count {
                    completionHandler?()
                    return
                }
                let alertText: (title: String, message: String)?
                if urls.count == 1 {
                    if TunnelArchiveFormat.matching(urls[0]) != nil && !configs.isEmpty {
                        alertText = (title: tr(format: "alertImportedFromZipTitle (%d)", numberSuccessful),
                                     message: tr(format: "alertImportedFromArchiveMessage (%1$d of %2$d)", numberSuccessful, configs.count))
                    } else {
                        alertText = lastFileImportErrorText ?? lastAddError?.alertText
                    }
                } else {
                    alertText = (title: tr(format: "alertImportedFromMultipleFilesTitle (%d)", numberSuccessful),
                                 message: tr(format: "alertImportedFromMultipleFilesMessage (%1$d of %2$d)", numberSuccessful, configs.count))
                }
                if let alertText = alertText {
                    errorPresenterType.showErrorAlert(title: alertText.title, message: alertText.message, from: sourceVC, onPresented: completionHandler)
                } else {
                    completionHandler?()
                }
            }
        }
    }
}
