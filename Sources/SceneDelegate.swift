import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = (scene as? UIWindowScene) else { return }

        window = ThemeWindow(windowScene: windowScene)
        window?.rootViewController = RootDrawerViewController()
        AppearanceManager.shared.apply()
        window?.makeKeyAndVisible()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        AppearanceManager.shared.apply()
        ReplyNoticeCenter.shared.start()
        // 从外部复制论坛帖子链接回到 App 时，检测剪贴板并提示进入帖子
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            (self?.window?.rootViewController as? RootDrawerViewController)?.checkClipboardForForumThreadLink()
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        ReplyNoticeCenter.shared.start()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        ReplyNoticeCenter.shared.stop()
    }
}