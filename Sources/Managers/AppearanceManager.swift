import UIKit

/// 外观模式：跟随系统 / 手动浅色 / 手动深色。
/// Theme 的颜色都是动态色，这里只负责给所有窗口设置 overrideUserInterfaceStyle 并刷新 CALayer 缓存的边框色。
final class AppearanceManager {
    static let shared = AppearanceManager()
    static let didChangeNotification = Notification.Name("AppearanceManager.didChange")

    private let followKey = "appearance_follow_system"
    private let darkKey = "appearance_dark_mode"
    private let defaults = UserDefaults.standard

    private init() {}

    /// 默认跟随系统
    var followsSystem: Bool {
        get {
            if defaults.object(forKey: followKey) == nil { return true }
            return defaults.bool(forKey: followKey)
        }
        set {
            defaults.set(newValue, forKey: followKey)
            apply()
        }
    }

    /// 仅在关闭「跟随系统外观」时生效
    var isDarkMode: Bool {
        get { defaults.bool(forKey: darkKey) }
        set {
            defaults.set(newValue, forKey: darkKey)
            apply()
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        if followsSystem { return .unspecified }
        return isDarkMode ? .dark : .light
    }

    func apply() {
        let style = interfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
        DispatchQueue.main.async {
            Theme.refreshBorders()
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}
