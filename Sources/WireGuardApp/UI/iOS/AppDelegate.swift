// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import SwiftUI
import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let logURL = FileManager.logFileURL
        #if targetEnvironment(simulator)
        if let logURL, FileManager.default.fileExists(atPath: logURL.path) {
            _ = FileManager.deleteFile(at: logURL)
        }
        #endif
        Logger.configureGlobal(tagged: "APP", withFilePath: logURL?.path)
        #if targetEnvironment(simulator)
        if logURL != nil { wg_log(.info, message: "Simulator activity log fixture") }
        #endif
        return true
    }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var actions: MobileTunnelActions?
    private var privacyCover: UIView?
    private var pendingActions: [(MobileTunnelActions) -> Void] = []

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        let loading = UIViewController()
        loading.view.backgroundColor = .systemBackground
        window.rootViewController = loading
        window.makeKeyAndVisible()

        if !options.urlContexts.isEmpty {
            let urls = options.urlContexts.map(\.url)
            pendingActions.append { $0.importFiles(urls, cleanupInbox: true) }
        } else if let shortcut = options.shortcutItem {
            _ = perform(shortcut)
        } else if let name = session.stateRestorationActivity?.userInfo?["tunnel"] as? String {
            pendingActions.append { $0.selection = $0.manager.tunnel(named: name) }
        }
        TunnelsManager.create { [weak self, weak window] result in
            guard let self, let window else { return }
            switch result {
            case .failure(let error):
                ErrorPresenter.showErrorAlert(error: error, from: window.rootViewController)
            case .success(let manager):
                let actions = MobileTunnelActions(manager: manager)
                self.actions = actions
                let host = UIHostingController(rootView: TunnelBrowser(manager: manager, actions: actions))
                actions.host = host
                window.rootViewController = host
                let pending = self.pendingActions
                self.pendingActions.removeAll()
                for action in pending { action(actions) }
            }
        }
    }

    private func whenReady(_ action: @escaping (MobileTunnelActions) -> Void) {
        if let actions { action(actions) } else { pendingActions.append(action) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        let urls = contexts.map(\.url)
        whenReady { $0.importFiles(urls, cleanupInbox: true) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        privacyCover?.removeFromSuperview()
        privacyCover = nil
        actions?.manager.refreshStatuses()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        if privacyCover == nil, let window {
            let cover = UIView(frame: window.bounds)
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.backgroundColor = .systemBackground
            window.addSubview(cover)
            privacyCover = cover
        }
        if let actions {
            UIApplication.shared.shortcutItems = QuickActionItem.createItems(allTunnelNames: actions.manager.tunnels.map(\.name))
        }
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let name = actions?.selection?.name else { return nil }
        let activity = NSUserActivity(activityType: "RestoreTunnelSelection")
        activity.userInfo = ["tunnel": name]
        return activity
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcut: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(perform(shortcut))
    }

    @discardableResult
    private func perform(_ shortcut: UIApplicationShortcutItem) -> Bool {
        guard shortcut.type == QuickActionItem.type else { return false }
        whenReady { actions in
            guard let tunnel = actions.manager.tunnel(named: shortcut.localizedTitle) else { return }
            actions.selection = tunnel
            switch tunnel.status {
            case .inactive: actions.manager.startActivation(of: tunnel)
            case .active: actions.manager.startDeactivation(of: tunnel)
            default: break
            }
        }
        return true
    }
}
