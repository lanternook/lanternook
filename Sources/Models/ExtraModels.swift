import Foundation

enum PostNoticeKind: String {
    case threadReply = "thread"
    case reply = "reply"
    case quote = "quote"
    case system = "system"

    var displayName: String {
        switch self {
        case .threadReply: return "主题回复"
        case .reply: return "回复"
        case .quote: return "引用"
        case .system: return "系统"
        }
    }
}

/// 帖子消息（notice.php?filter=threads）
struct PostNoticeItem {
    let kind: PostNoticeKind
    let title: String
    let info: String
    let author: String
    let tid: Int?
    let pid: Int?
    let time: String
    let isNew: Bool

    var key: String {
        "\(kind.rawValue)|\(tid ?? 0)|\(pid ?? 0)|\(title)|\(time)"
    }
}

/// 我的帖子 / 我的回复（my.php）
struct MyContentItem {
    let tid: Int?
    let pid: Int?
    let title: String
    let replyText: String?
    let time: String
    let forumName: String?
}

struct MyContentPage {
    let items: [MyContentItem]
    let hasMore: Bool
}
