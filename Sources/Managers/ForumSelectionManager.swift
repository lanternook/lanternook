import Foundation

/// 侧栏版块管理：侧栏底部列出常用版块（可多选配置，默认 Discovery(2) 和 Buy & Sell(6)），
/// 点击版块即打开该版块列表；首页顶部显示当前版块，可下拉切换。
/// 纯本地持久化（UserDefaults），联网拉到完整版块列表后缓存到本地供选择页使用。
final class ForumSelectionManager {
    static let shared = ForumSelectionManager()
    static let didChangeNotification = Notification.Name("ForumSelectionManager.didChange")
    static let activeForumDidChangeNotification = Notification.Name("ForumSelectionManager.activeForumDidChange")

    private let selectedFidsKey = "selected_forum_fids"
    private let activeFidKey = "active_forum_fid"
    private let catalogKey = "forum_selection_catalog"

    /// NG 版默认关注版块：Discovery (2)、Buy & Sell (6)
    static let defaultSelectedFids: [Int] = [2, 6]

    static let builtInForums: [Forum] = [
        Forum(fid: 2, name: "Discovery", description: "Discovery 综合讨论区", threadCount: 0, postCount: 0),
        Forum(fid: 6, name: "Buy & Sell 交易服务区", description: "Buy & Sell 交易服务区", threadCount: 0, postCount: 0)
    ]

    private var cachedForums: [Forum] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: catalogKey),
           let list = try? JSONDecoder().decode([Forum].self, from: data) {
            cachedForums = list
        }
    }

    // MARK: - 选择状态

    var selectedFids: [Int] {
        get {
            if let arr = UserDefaults.standard.array(forKey: selectedFidsKey) as? [Int], !arr.isEmpty {
                return arr
            }
            return Self.defaultSelectedFids
        }
        set {
            var unique: [Int] = []
            for fid in newValue where !unique.contains(fid) {
                unique.append(fid)
            }
            let final = unique.isEmpty ? Self.defaultSelectedFids : unique
            let oldActive = activeFid
            UserDefaults.standard.set(final, forKey: selectedFidsKey)
            if !final.contains(oldActive) {
                UserDefaults.standard.set(final[0], forKey: activeFidKey)
                NotificationCenter.default.post(name: Self.activeForumDidChangeNotification, object: nil)
            }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    // MARK: - 当前打开的版块

    /// 首页当前展示的版块 fid
    var activeFid: Int {
        get {
            if let stored = UserDefaults.standard.object(forKey: activeFidKey) as? Int, stored > 0 {
                return stored
            }
            return selectedFids.first ?? Self.defaultSelectedFids.first ?? 2
        }
        set {
            let old = activeFid
            UserDefaults.standard.set(newValue, forKey: activeFidKey)
            if old != newValue {
                NotificationCenter.default.post(name: Self.activeForumDidChangeNotification, object: nil)
            }
        }
    }

    func setActive(_ fid: Int) {
        guard fid > 0 else { return }
        activeFid = fid
    }

    var activeForum: Forum {
        let fid = activeFid
        return availableForums.first(where: { $0.fid == fid })
            ?? Self.builtInForums.first(where: { $0.fid == fid })
            ?? Forum(fid: fid, name: "版块 \(fid)", description: "", threadCount: 0, postCount: 0)
    }

    var selectedForums: [Forum] {
        let all = availableForums
        return selectedFids.compactMap { fid in
            all.first(where: { $0.fid == fid }) ?? Self.builtInForums.first(where: { $0.fid == fid })
        }
    }

    /// 可选版块：内置的 Discovery / Buy & Sell + 网络拉到的全部版块
    var availableForums: [Forum] {
        var list = Self.builtInForums
        for forum in cachedForums where !list.contains(where: { $0.fid == forum.fid }) {
            list.append(forum)
        }
        return list
    }

    /// 侧栏/标题上的短名：Discovery、Buy & Sell，其余用版块原名
    func shortName(for fid: Int) -> String {
        if fid == 2 { return "Discovery" }
        if fid == 6 { return "Buy & Sell" }
        if let forum = availableForums.first(where: { $0.fid == fid }) {
            return forum.name
        }
        return "版块 \(fid)"
    }

    func shortName(for forum: Forum) -> String {
        return shortName(for: forum.fid)
    }

    func isSelected(_ fid: Int) -> Bool {
        return selectedFids.contains(fid)
    }

    func select(_ fid: Int) {
        guard !isSelected(fid) else { return }
        var fids = selectedFids
        fids.append(fid)
        selectedFids = fids
    }

    /// 取消选择；至少保留一个版块，返回是否成功取消
    @discardableResult
    func deselect(_ fid: Int) -> Bool {
        var fids = selectedFids
        guard fids.contains(fid) else { return true }
        if fids.count <= 1 { return false }
        fids.removeAll { $0 == fid }
        selectedFids = fids
        return true
    }

    /// 切换选择；返回操作后是否处于选中状态
    @discardableResult
    func toggle(_ fid: Int) -> Bool {
        if isSelected(fid) {
            if deselect(fid) {
                return false
            }
            return true
        }
        select(fid)
        return true
    }

    func resetToDefault() {
        selectedFids = Self.defaultSelectedFids
    }

    // MARK: - 版块目录缓存

    func updateCatalog(_ forums: [Forum]) {
        guard !forums.isEmpty else { return }
        var merged = forums
        for builtIn in Self.builtInForums where !merged.contains(where: { $0.fid == builtIn.fid }) {
            merged.insert(builtIn, at: 0)
        }
        cachedForums = merged
        if let data = try? JSONEncoder().encode(merged) {
            UserDefaults.standard.set(data, forKey: catalogKey)
        }
    }
}