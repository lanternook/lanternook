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