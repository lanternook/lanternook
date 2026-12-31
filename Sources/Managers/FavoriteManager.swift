import Foundation

enum FavoriteError: LocalizedError {
    case notLoggedIn
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return "请先登录后再同步收藏"
        case .failed(let message):
            return message
        }
    }
}

/// 帖子收藏管理器：与论坛服务端「我的收藏」同步。
/// - 本地保存一份缓存用于离线快速展示；
/// - 打开收藏页/帖子详情时请求 `my.php?item=favorites&type=thread` 拉取最新收藏；
/// - 收藏/取消收藏调用 Discuz AJAX `my.php?item=favorites&action=add|remove&inajax=1`。
final class FavoriteManager {
    static let shared = FavoriteManager()

    /// 收藏变化时发出，首页/详情页/收藏页据此刷新
    static let didChangeNotification = Notification.Name("FavoriteManager.didChange")

    private let storageKey = "favorite_threads_data"
    private let lastSyncedKey = "favorite_threads_last_synced"

    private init() {}

    /// 全部收藏，最近收藏在前
    var favorites: [FavoriteThread] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([FavoriteThread].self, from: data) else {
            return []
        }
        return list.sorted { $0.favoritedAt > $1.favoritedAt }
    }

    /// 收藏的帖子（按收藏时间倒序），首页直接展示
    var favoriteThreads: [ForumThread] {
        favorites.map { $0.thread }
    }

    var lastSyncedAt: Date? {
        return UserDefaults.standard.object(forKey: lastSyncedKey) as? Date
    }

    func isFavorited(tid: Int) -> Bool {
        favorites.contains { $0.thread.tid == tid }
    }

    /// 从论坛服务端拉取全部收藏主题并替换本地缓存（最多翻 20 页）。
    @discardableResult
    func refreshFromServer() async throws -> [FavoriteThread] {
        guard LoginManager.shared.isLoggedIn else { throw FavoriteError.notLoggedIn }

        var collected: [MyContentItem] = []
        var seenTids = Set<Int>()
        var page = 1
        var hasMore = true
        while hasMore && page <= 20 {
            let result = try await NetworkManager.shared.fetchFavoritesPage(page: page)
            for item in result.items {
                guard let tid = item.tid, !seenTids.contains(tid) else { continue }
                seenTids.insert(tid)
                collected.append(item)
            }
            hasMore = result.hasMore
            page += 1
        }

        let now = Date()
        let list: [FavoriteThread] = collected.enumerated().compactMap { index, item in
            guard let tid = item.tid else { return nil }
            let thread = ForumThread(
                tid: tid,
                title: item.title,
                author: "",
                authorUid: 0,
                replyCount: 0,
                viewCount: 0,
                lastPostDate: item.time,
                lastPostAuthor: "",
                forumName: item.forumName
            )
            // 按服务端返回顺序（通常最近收藏在前）稳定排序
            return FavoriteThread(thread: thread, favoritedAt: now.addingTimeInterval(-Double(index)))
        }
        save(list)
        UserDefaults.standard.set(now, forKey: lastSyncedKey)
        return list
    }

    /// 切换收藏状态：先请求服务端，成功后更新本地缓存；返回切换后是否为「已收藏」。
    @discardableResult
    func toggle(_ thread: ForumThread) async throws -> Bool {
        guard LoginManager.shared.isLoggedIn else { throw FavoriteError.notLoggedIn }
        let shouldAdd = !isFavorited(tid: thread.tid)
        _ = try await NetworkManager.shared.favoriteAction(tid: thread.tid, add: shouldAdd)
        if shouldAdd {
            addLocal(thread)
        } else {
            removeLocal(tid: thread.tid)
        }
        return shouldAdd
    }

    func addLocal(_ thread: ForumThread) {
        var list = favorites.filter { $0.thread.tid != thread.tid }
        list.append(FavoriteThread(thread: thread, favoritedAt: Date()))
        save(list)
    }

    func removeLocal(tid: Int) {
        let list = favorites.filter { $0.thread.tid != tid }
        save(list)
    }

    private func save(_ list: [FavoriteThread]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
            }
        }
    }
}
