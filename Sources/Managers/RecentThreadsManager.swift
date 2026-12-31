import Foundation

/// 最近浏览过的帖子（本地保存，最多 100 条），供侧栏「历史」页展示。
struct RecentThread: Codable {
    let thread: ForumThread
    let forumName: String?
    let viewedAt: Date
}

final class RecentThreadsManager {
    static let shared = RecentThreadsManager()
    static let didChangeNotification = Notification.Name("RecentThreadsManager.didChange")

    private let storageKey = "recent_viewed_threads"
    private let maxCount = 100

    private init() {}

    var items: [RecentThread] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([RecentThread].self, from: data) else {
            return []
        }
        return list.sorted { $0.viewedAt > $1.viewedAt }
    }

    func record(thread: ForumThread, forumName: String?) {
        var list = items.filter { $0.thread.tid != thread.tid }
        var stored = thread
        if stored.forumName == nil {
            stored.forumName = forumName
        }
        list.insert(RecentThread(thread: stored, forumName: stored.forumName ?? forumName, viewedAt: Date()), at: 0)
        if list.count > maxCount {
            list = Array(list.prefix(maxCount))
        }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }
}