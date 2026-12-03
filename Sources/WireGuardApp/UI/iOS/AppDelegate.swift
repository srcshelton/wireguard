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
    private let tools = MainViewController()
    private var privacyCover: UIView?
    private var pendingToolActions: [() -> Void] = []
    private var manager: TunnelsManager? { tools.tunnelsManager }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        tools.onTunnelsManagerReady = { [weak self] manager in
            guard let self else { return }
            // The in-memory manager can become ready while UIKit is still
            // attaching its initial controller to this scene.
            DispatchQueue.main.async { [weak self] in
                self?.showBrowser(manager: manager, window: window, options: options, session: session)
            }
        }
        window.rootViewController = tools
        window.makeKeyAndVisible()
    }

    private func showBrowser(manager: TunnelsManager, window: UIWindow, options: UIScene.ConnectionOptions, session: UISceneSession) {
        let browser = TunnelBrowser(manager: manager) { [weak self] in self?.presentTools() }
        let host = UIHostingController(rootView: browser)
        window.rootViewController = host
        self.tools.browserPresenter = host
        defer {
            let pending = pendingToolActions
            pendingToolActions.removeAll()
            for action in pending { presentTools(action) }
        }
        if let url = options.urlContexts.first?.url {
            self.presentTools { self.tools.importFromDisposableFile(url: url) }
        } else if let shortcut = options.shortcutItem {
            self.perform(shortcut)
        } else if let name = session.stateRestorationActivity?.userInfo?["tunnel"] as? String {
            self.presentTools { self.tools.showTunnelDetailForTunnel(named: name, animated: false, shouldToggleStatus: false) }
        }
    }

    private func presentTools(_ completion: (() -> Void)? = nil) {
        if tools.browserPresenter == nil, let completion {
            pendingToolActions.append(completion)
            return
        }
        guard let root = window?.rootViewController, root !== tools, tools.presentingViewController == nil else {
            completion?()
            return
        }
        tools.modalPresentationStyle = .pageSheet
        root.present(tools, animated: true, completion: completion)
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        presentTools { self.tools.importFromDisposableFile(url: url) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        privacyCover?.removeFromSuperview()
        privacyCover = nil
        manager?.refreshStatuses()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        if privacyCover == nil, let window {
            let cover = UIView(frame: window.bounds)
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.backgroundColor = .systemBackground
            window.addSubview(cover)
            privacyCover = cover
        }
        guard let names = tools.allTunnelNames() else { return }
        UIApplication.shared.shortcutItems = QuickActionItem.createItems(allTunnelNames: names)
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let navigation = tools.viewControllers.last as? UINavigationController,
              let detail = navigation.topViewController as? TunnelDetailTableViewController,
              tools.viewIfLoaded?.window != nil else { return nil }
        let activity = NSUserActivity(activityType: "RestoreTunnelSelection")
        activity.userInfo = ["tunnel": detail.tunnel.name]
        return activity
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcut: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(perform(shortcut))
    }

    @discardableResult
    private func perform(_ shortcut: UIApplicationShortcutItem) -> Bool {
        guard shortcut.type == QuickActionItem.type else { return false }
        presentTools {
            self.tools.showTunnelDetailForTunnel(named: shortcut.localizedTitle, animated: false, shouldToggleStatus: true)
        }
        return true
    }
}
