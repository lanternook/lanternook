import Foundation

// MARK: - Text format & inline spans
// Ported from hipda-next-ng/core-parser (Kotlin) — keep names/fields aligned with the
// original models so future updates from upstream are easy to diff.

/// 正文行内文字格式标记（不可变值对象）。
struct TextFormat: Equatable, Codable {
    var bold: Bool = false
    var italic: Bool = false
    var underline: Bool = false
    var strikethrough: Bool = false
    var smallFont: Bool = false
    /// 原样透传 HTML `<font color="...">` 的 CSS 颜色字符串，由渲染层做深浅色可读性适配。
    var rawColor: String? = nil

    static let plain = TextFormat()

    var isPlain: Bool {
        !bold && !italic && !underline && !strikethrough && !smallFont && rawColor == nil
    }
}

/// 文本块内有序的行内富文本元素。
enum InlineSpan: Equatable, Codable {
    case plain(text: String, format: TextFormat)
    /// 行内超链接（`<a>`、纯文本 URL 自动识别、小字号旧域名 `.hi-pda.com` 替换）。
    case link(label: String, url: String, isSmallFont: Bool)
    /// 行内邮箱地址。
    case email(String)
    /// 行内论坛表情。normalizedKey 形如 `default_smile`。
    case emoji(normalizedKey: String, rawSrc: String)
    /// 行内内置小图标记（老帖的 WIN 角标等）。
    case smallImage(key: String, rawSrc: String)
    /// 行内显式换行。
    case lineBreak
}

/// 帖子楼层正文结构化内容块。
enum ContentBlock: Equatable, Codable {
    case text([InlineSpan])
    /// Discuz 代码块原文，保留行首空格、制表符与空行。
    case code(String)
    /// 引用块（`div.quote`）。
    case quote(
        authorAndTime: String,
        contentHtml: String,
        contentText: String,
        targetTid: String?,
        targetPid: String?
    )
    /// 跳楼回复标记（`回复 N# Author`）。
    case goToFloor(
        label: String,
        targetTid: String?,
        targetPid: String?,
        floor: Int,
        author: String
    )
    /// 正文或附件图片块。
    /// - fullUrl: 原图优先地址（onclick zoom > file > thumbUrl > 外链 src）
    /// - thumbUrl: 缩略图（仅当 src 含 `thumb.`）
    case image(fullUrl: String, thumbUrl: String?, fileSizeBytes: Int64)
    /// 附件块。
    case attachment(url: String, title: String, description: String?)
    /// 提示信息块（锁定楼层、缺失正文、空正文等）。
    case notice(String)
}

extension ContentBlock {
    /// 将 `authorAndTime` 按 `"发表于"` 拆出原作者名。
    static func quoteAuthor(from authorAndTime: String) -> String? {
        let value = authorAndTime.components(separatedBy: "发表于").first ?? ""
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 将 `authorAndTime` 按 `"发表于"` 拆出原发帖时间。
    static func quoteTime(from authorAndTime: String) -> String? {
        let parts = authorAndTime.components(separatedBy: "发表于")
        guard parts.count >= 2 else { return nil }
        let value = parts.dropFirst().joined(separator: "发表于")
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Poll models

struct PollOption: Equatable, Codable {
    let optionId: String?
    let text: String
    let ratesText: String?
}

struct ThreadPoll: Equatable, Codable {
    let titleHtml: String
    let timerHtml: String?
    let formhash: String?
    let maxChoices: Int
    let options: [PollOption]
    let footer: String?
    let titleText: String
    let timerText: String?

    var isMultipleChoice: Bool { maxChoices > 1 }

    var combinedTitleHtml: String {
        if let timer = timerHtml, !timer.isEmpty {
            return "\(titleHtml)<br>\(timer)"
        }
        return titleHtml
    }
}

// MARK: - Floor & page models

/// 帖子详情单楼层不可变模型（对应 NG `PostFloor`）。
struct PostFloor: Equatable {
    let postId: String
    let floor: Int
    let page: Int
    let uid: String
    let author: String
    let avatarUrl: String?
    let timePost: String
    let isWarned: Bool
    let postStatus: String?
    let signature: String?
    let poll: ThreadPoll?
    let blocks: [ContentBlock]

    /// 当前楼层内全部图片块（按出现顺序）。
    var images: [ContentBlock] {
        blocks.filter {
            if case .image = $0 { return true }
            return false
        }
    }
}

/// 帖子详情页（`viewthread.php`）顶层解析结果（对应 NG `ThreadDetailPage`）。
struct ThreadDetailPage {
    let tid: String?
    let fid: Int
    let title: String
    let page: Int
    let lastPage: Int
    let floors: [PostFloor]
    let hasPostList: Bool

    func findFloor(postId: String) -> PostFloor? {
        floors.first { $0.postId == postId }
    }
}