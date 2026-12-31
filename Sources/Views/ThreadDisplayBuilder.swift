import Foundation

/// 一条回复关系：该楼层回复的是哪个楼层（仅当目标楼层在当前已加载的楼层里时才建立）。
struct ThreadReplyInfo {
    let targetPid: Int
    let targetFloor: Int
    let targetAuthor: String
    /// 嵌套层级：直接回复目标楼层 = 1，回复的回复 = 2（最多 2 层缩进）
    let depth: Int
}

/// 帖子详情列表的展示项：普通楼层 reply 为 nil；回复楼层挂在目标楼层下方并带 reply 信息。
struct ThreadDisplayItem {
    let post: ForumPost
    let reply: ThreadReplyInfo?
    /// 挂在当前楼层下的回复总数（含多级回复），用于楼层左下角回复数
    let replyCount: Int
}

/// 把线性的楼层列表整理成「回复挂到被回复楼层下面」的树形顺序。
///
/// 判定回复目标的依据（来自 core-parser 的内容块）：
/// 1. `.goToFloor(..., targetPid, floor, author)` —— 帖内「回复 N# 作者」的跳楼标记；
/// 2. `.quote(..., targetPid)` —— 引用某楼的引用块。
/// 目标 pid 不在当前已加载楼层里（例如在上一页 / 下一页）时保持顶层顺序，正文里仍按原样显示引用/回复标记。
enum ThreadDisplayBuilder {

    static func build(from posts: [ForumPost]) -> [ThreadDisplayItem] {
        guard !posts.isEmpty else { return [] }

        var pidToIndex: [Int: Int] = [:]
        for (index, post) in posts.enumerated() where post.pid > 0 {
            if pidToIndex[post.pid] == nil { pidToIndex[post.pid] = index }
        }

        // 每个楼层直接回复的目标楼层下标
        var parent: [Int: Int] = [:]
        for (index, post) in posts.enumerated() {
            guard let targetPid = replyTargetPid(in: post),
                  let targetIndex = pidToIndex[targetPid],
                  targetIndex != index else { continue }
            parent[index] = targetIndex
        }

        // 断环：A 引用 B、B 又引用 A 时，把成环的那条边降级为普通楼层，避免死循环/丢楼
        for start in Array(parent.keys) {
            var seen: Set<Int> = [start]
            var cursor = parent[start]!
            var cycle = false
            while true {
                if seen.contains(cursor) { cycle = true; break }
                seen.insert(cursor)
                guard let next = parent[cursor] else { break }
                cursor = next
            }
            if cycle { parent[start] = nil }
        }

        var children: [Int: [Int]] = [:]
        for (child, target) in parent {
            children[target, default: []].append(child)
        }
        for key in Array(children.keys) {
            children[key]?.sort()
        }

        var items: [ThreadDisplayItem] = []
        var visited = Set<Int>()

        /// 输出该楼层及其子回复，返回该楼层下的回复总数（含多级）。
        func emit(_ index: Int, depth: Int) -> Int {
            guard !visited.contains(index) else { return 0 }
            visited.insert(index)
            let post = posts[index]
            var info: ThreadReplyInfo?
            if let targetIndex = parent[index] {
                let target = posts[targetIndex]
                info = ThreadReplyInfo(
                    targetPid: target.pid,
                    targetFloor: target.floorNumber,
                    targetAuthor: target.author,
                    depth: max(1, depth)
                )
            }
            let slot = items.count
            items.append(ThreadDisplayItem(post: post, reply: info, replyCount: 0))
            var total = 0
            if let kids = children[index] {
                for child in kids {
                    let childAlreadyVisited = visited.contains(child)
                    let childTotal = emit(child, depth: min(depth + 1, 2))
                    if !childAlreadyVisited {
                        total += 1 + childTotal
                    }
                }
            }
            items[slot] = ThreadDisplayItem(post: post, reply: info, replyCount: total)
            return total
        }

        // 先按原顺序输出顶层楼层，每个楼层后面紧跟挂在它下面的回复
        for index in posts.indices where parent[index] == nil {
            emit(index, depth: 0)
        }
        // 兜底：理论上不会剩下未访问楼层
        for index in posts.indices where !visited.contains(index) {
            emit(index, depth: 0)
        }
        return items
    }

    /// 找出该楼层回复的目标 pid：优先「回复 N# 作者」跳楼标记，其次引用块里的目标 pid。
    static func replyTargetPid(in post: ForumPost) -> Int? {
        guard let blocks = post.blocks, !blocks.isEmpty else { return nil }
        for block in blocks {
            if case .goToFloor(_, _, let targetPid, let floor, _) = block,
               floor > 0, let raw = targetPid, let pid = Int(raw), pid > 0 {
                return pid
            }
        }
        for block in blocks {
            if case .quote(_, _, _, _, let targetPid) = block,
               let raw = targetPid, let pid = Int(raw), pid > 0 {
                return pid
            }
        }
        return nil
    }
}
