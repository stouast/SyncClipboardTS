import UIKit

@objc(AppDelegate)
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 即使由桌面小组件通过 ActivateSuspended 在后台静默拉起（不创建前台 UIWindowScene），
        // 也在入口处立即启动剪贴板监听、WebDAV 轮询与左下角存活呼吸小绿点。
        Task { @MainActor in
            SyncEngine.shared.start()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let cfg = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        cfg.delegateClass = SceneDelegate.self
        return cfg
    }
}
