import Foundation

/// 帖子列表显示过滤：设置里可屏蔽置顶帖、广告帖，持久化到 UserDefaults。
final class ThreadListSettings {

    static let shared = ThreadListSettings()

    static let didChangeNotification = Notification.Name("ThreadListSettingsDidChange")

    private let defaults = UserDefaults.standard
    private let hidesStickyKey = "thread_list_hide_sticky"
    private let hidesAdKey = "thread_list_hide_ad"

    private init() {}

    var hidesStickyThreads: Bool {
        get { defaults.bool(forKey: hidesStickyKey) }
        set {
            guard newValue != hidesStickyThreads else { return }
            defaults.set(newValue, forKey: hidesStickyKey)
            notifyChange()
        }
    }

    var hidesAdThreads: Bool {
        get { defaults.bool(forKey: hidesAdKey) }
        set {
            guard newValue != hidesAdThreads else { return }
            defaults.set(newValue, forKey: hidesAdKey)
            notifyChange()
        }
    }

    func reset() {
        defaults.removeObject(forKey: hidesStickyKey)
        defaults.removeObject(forKey: hidesAdKey)
        notifyChange()
    }

    func shouldShow(_ thread: ForumThread) -> Bool {
        if hidesStickyThreads && thread.isStickyThread { return false }
        if hidesAdThreads && thread.isAdThread { return false }
        return true
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}
