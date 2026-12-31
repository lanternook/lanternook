import UIKit

extension UIApplication {
    /// 当前最顶层可用来 present / push 的控制器（兼容 RootDrawer 的 child nav 与模态栈）。
    func topMostViewController(from base: UIViewController? = nil) -> UIViewController? {
        let root = base ?? connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?.rootViewController
        guard let root = root else { return nil }
        if let nav = root as? UINavigationController {
            return nav.visibleViewController.flatMap { topMostViewController(from: $0) } ?? nav
        }
        if let tab = root as? UITabBarController, let selected = tab.selectedViewController {
            return topMostViewController(from: selected)
        }
        if let presented = root.presentedViewController {
            return topMostViewController(from: presented)
        }
        if let child = root.children.last {
            return topMostViewController(from: child)
        }
        return root
    }
}

/// 用最小字段构造一个可打开帖子详情的 ForumThread（用于消息/我的帖子/我的回复列表）。
func makeMinimalThread(tid: Int, title: String, author: String = "", time: String = "") -> ForumThread {
    return ForumThread(
        tid: tid,
        title: title.isEmpty ? "帖子 \(tid)" : title,
        author: author,
        authorUid: 0,
        replyCount: 0,
        viewCount: 0,
        lastPostDate: time,
        lastPostAuthor: author
    )
}
