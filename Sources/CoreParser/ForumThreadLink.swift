import Foundation

/// 解析到的论坛帖子地址信息。
struct ForumThreadLink: Equatable {
    let tid: Int
    let page: Int?
    let pid: Int?
}

/// 识别 4D4Y / Hi-PDA 论坛帖子链接（viewthread.php、redirect.php 跳楼地址）。
/// 纯 Foundation 实现，CoreParser 测试与 App 共用。
enum ForumLinkParser {

    /// 把正文里的原始链接字符串规范化成 URL：
    /// - 解码 `&amp;`
    /// - 补齐协议相对地址 `//...`
    /// - 相对路径按论坛根地址 `https://www.4d4y.com/forum/` 解析
    static func normalizedURL(from raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&amp;", with: "&")
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if let url = URL(string: s), url.scheme != nil {
            return url
        }
        let base = URL(string: "https://www.4d4y.com/forum/")
        return URL(string: s, relativeTo: base)?.absoluteURL
    }

    static func forumThreadLink(from raw: String) -> ForumThreadLink? {
        guard let url = normalizedURL(from: raw) else { return nil }
        return forumThreadLink(from: url)
    }

    static func forumThreadLink(from url: URL) -> ForumThreadLink? {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        guard let host = url.host?.lowercased(), isForumHost(host) else { return nil }

        let path = url.path.lowercased()
        guard path.contains("viewthread.php") || path.contains("redirect.php") else { return nil }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func intValue(_ names: [String]) -> Int? {
            for name in names {
                if let value = items.first(where: { $0.name.lowercased() == name })?.value,
                   let number = Int(value), number > 0 {
                    return number
                }
            }
            return nil
        }

        let tid = intValue(["tid", "ptid"])
        guard let threadId = tid else { return nil }
        let page = intValue(["page"])
        let pid = intValue(["pid"])
        return ForumThreadLink(tid: threadId, page: page, pid: pid)
    }

    private static func isForumHost(_ host: String) -> Bool {
        let domains = ["4d4y.com", "hi-pda.com"]
        for domain in domains {
            if host == domain || host.hasSuffix("." + domain) {
                return true
            }
        }
        return false
    }
}
