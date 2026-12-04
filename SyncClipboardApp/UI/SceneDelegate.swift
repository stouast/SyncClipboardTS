import UIKit
import SwiftUI

@objc(SceneDelegate)
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let rootView = MainDashboardView()
            .environmentObject(SyncEngine.shared)
            .environmentObject(HistoryStore.shared)

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: rootView)
        self.window = window
        window.makeKeyAndVisible()

        if let urlContext = connectionOptions.urlContexts.first {
            handleDeepLink(urlContext.url)
        }

        SCTOverlayIndicator.shared().refreshOrientation()
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate previousCoordinateSpace: UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        SCTOverlayIndicator.shared().refreshOrientation()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        Task { @MainActor in
            SyncEngine.shared.consumePendingShareIfNeeded()
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let url = URLContexts.first?.url {
            handleDeepLink(url)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "syncclipboardts" else { return }
        let host = url.host?.lowercased() ?? ""
        Task { @MainActor in
            switch host {
            case "pull":
                await SyncEngine.shared.pullFromRemoteNow(manual: true)
            case "push":
                await SyncEngine.shared.pushLocalClipboardNow(manual: true)
            case "sync":
                await SyncEngine.shared.pullFromRemoteNow(manual: true)
            default:
                break
            }
        }
    }
}
