import UIKit
import ObjectiveC

/// 全局配色：所有颜色都是动态颜色（UIColor dynamicProvider），
/// 跟随系统浅色 / 深色外观自动切换，无需手动刷新。
enum Theme {
    // MARK: - Dynamic Colors

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark ? dark : light
        }
    }

    // 浅色：浅灰底 + 白卡片 + 深色文字；深色：原暗色方案（近黑底 + 深灰卡片 + 浅色文字）
    static let background = dynamic(
        light: UIColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1.0), // #F2F2F7
        dark: UIColor(red: 0.039, green: 0.039, blue: 0.059, alpha: 1.0)   // #0A0A0F
    )
    static let foreground = dynamic(
        light: UIColor(red: 0.110, green: 0.110, blue: 0.118, alpha: 1.0), // #1C1C1E
        dark: UIColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 1.0)   // #F5F5F7
    )
    static let card = dynamic(
        light: UIColor.white,                                              // #FFFFFF
        dark: UIColor(red: 0.086, green: 0.086, blue: 0.114, alpha: 1.0)   // #16161D
    )
    static let primary = dynamic(
        light: UIColor(red: 0.310, green: 0.275, blue: 0.898, alpha: 1.0), // #4F46E5
        dark: UIColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 1.0)   // #6366F1
    )
    static let primaryForeground = UIColor.white
    static let secondary = dynamic(
        light: UIColor(red: 0.898, green: 0.898, blue: 0.922, alpha: 1.0), // #E5E5EB
        dark: UIColor(red: 0.118, green: 0.118, blue: 0.157, alpha: 1.0)   // #1E1E28
    )
    static let muted = dynamic(
        light: UIColor(red: 0.914, green: 0.914, blue: 0.937, alpha: 1.0), // #E9E9EF
        dark: UIColor(red: 0.153, green: 0.153, blue: 0.184, alpha: 1.0)   // #27272F
    )
    static let border = dynamic(
        light: UIColor(white: 0.0, alpha: 0.12),
        dark: UIColor(white: 1.0, alpha: 0.08)
    )
    /// 列表行之间的细分隔线
    static let separatorLine = dynamic(
        light: UIColor(white: 0.0, alpha: 0.10),
        dark: UIColor(white: 1.0, alpha: 0.07)
    )

    // MARK: - Semantic Colors
    static let cardBackground = card
    static let cellBackground = card
    static let tableBackground = background
    static let separator = border

    // MARK: - Text Colors
    static let titleText = foreground
    static let bodyText = foreground
    static let secondaryText = dynamic(
        light: UIColor(red: 0.420, green: 0.420, blue: 0.459, alpha: 1.0), // #6B6B75
        dark: UIColor(red: 0.6, green: 0.6, blue: 0.65, alpha: 1.0)
    )
    static let linkText = primary

    // MARK: - Tint Color
    static let tint = primary

    // MARK: - Border Registry（CALayer.borderColor 不会自动跟随动态颜色，这里统一登记并在外观切换时刷新）

    private static let borderColorKey = UnsafeRawPointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1))
    private static let borderViews = NSHashTable<UIView>.weakObjects()

    /// 给 view 设置跟随浅/深色的边框颜色（宽度可一并设置，传 nil 则保留已有宽度）。
    static func applyBorder(_ view: UIView, color: UIColor = Theme.border, width: CGFloat? = nil) {
        if let width = width {
            view.layer.borderWidth = width
        }
        objc_setAssociatedObject(view, borderColorKey, color, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        view.layer.borderColor = color.resolvedColor(with: view.traitCollection).cgColor
        borderViews.add(view)
    }

    /// 外观切换时刷新所有登记过的边框颜色。
    static func refreshBorders() {
        for view in borderViews.allObjects {
            guard let color = objc_getAssociatedObject(view, borderColorKey) as? UIColor else { continue }
            view.layer.borderColor = color.resolvedColor(with: view.traitCollection).cgColor
        }
    }

    // MARK: - Apply Global Appearance

    static func applyAppearance() {
        // Navigation bar
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = card
        nav.titleTextAttributes = [.foregroundColor: foreground]
        nav.largeTitleTextAttributes = [.foregroundColor: foreground]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = primary

        // Tab bar
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = card
        tab.stackedLayoutAppearance.normal.iconColor = secondaryText
        tab.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: secondaryText]
        tab.stackedLayoutAppearance.selected.iconColor = primary
        tab.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: primary]
        UITabBar.appearance().standardAppearance = tab
        if #available(iOS 15.0, *) {
            UITabBar.appearance().scrollEdgeAppearance = tab
        }
        UITabBar.appearance().tintColor = primary

        // Table view
        UITableView.appearance().backgroundColor = background
        UITableView.appearance().separatorColor = border
        UITableViewCell.appearance().backgroundColor = .clear

        // Refresh control
        UIRefreshControl.appearance().tintColor = primary
    }
}

/// 窗口淡入深/浅色切换时，通知主题刷新用 cgColor 缓存的边框。
final class ThemeWindow: UIWindow {

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (_: ThemeWindow, _: UITraitCollection) in
                Theme.refreshBorders()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 视图首次挂到窗口时 traitCollection 才确定，这里兜底刷新一次边框颜色
        Theme.refreshBorders()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #available(iOS 17.0, *) { return }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            Theme.refreshBorders()
        }
    }
}
