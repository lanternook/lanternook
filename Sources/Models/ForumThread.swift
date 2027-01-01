import Foundation

struct ForumThread: Codable {
    let tid: Int
    let title: String
    let author: String
    let authorUid: Int
    let replyCount: Int
    let viewCount: Int
    let lastPostDate: String
    let lastPostAuthor: String
    /// 列表页该帖分页链接里解析出的最大页码（旧缓存/未解析到时为 nil，视为 1 页）
    var maxPage: Int? = nil
    /// 帖子所属版块短名（仅合并列表/收藏/历史等场景填充，用于在行内标注来源）
    var forumName: String? = nil
    /// 帖子所属版块 fid（列表接口填充，编辑帖子时用；旧缓存/收藏等可能为 nil）
    var fid: Int? = nil
    /// 是否为版块内置顶帖（旧缓存可能没有该字段）
    var isSticky: Bool? = nil
    /// 是否为广告/推广帖（旧缓存可能没有该字段）
    var isAd: Bool? = nil

    var isStickyThread: Bool { isSticky ?? false }
    var isAdThread: Bool { isAd ?? false }

    /// 帖子总页数（至少 1）
    var pageCount: Int { max(1, maxPage ?? 1) }

    var displayTitle: String {
        if title.count > 50 {
            return String(title.prefix(50)) + "..."
        }
        return title
    }
}
