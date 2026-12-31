import Foundation
import SwiftSoup

/// 解析 notice.php?filter=threads 与 my.php?item=threads / posts。
/// 结构对照 NG：NotifyParser、SimpleListParser 以及 samples/simple_list 下的 fixtures。
enum ExtraListParser {

    // MARK: - Helpers

    private static func string(_ element: Element?) -> String {
        guard let element = element else { return "" }
        return ((try? element.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func attr(_ element: Element?, _ name: String) -> String {
        guard let element = element else { return "" }
        return (try? element.attr(name)) ?? ""
    }

    private static func clean(_ text: String) -> String {
        let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(text)
        return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func first(_ parent: Element, _ selector: String) -> Element? {
        guard let elements = try? parent.select(selector) else { return nil }
        return elements.first()
    }

    private static func intParam(_ url: String?, _ name: String) -> Int? {
        guard let value = DiscuzUrlHelper.extractQueryParam(url, name) else { return nil }
        return Int(value)
    }

    /// 列表页最大页码（div.pages 内 a/strong 的页码数字或 page=N）
    private static func maxPage(in doc: Document) -> Int {
        var result = 1
        guard let elements = try? doc.select("div.pages a, div.pages strong") else { return result }
        for el in elements {
            let text = string(el)
            if let n = Int(text), n > result { result = n }
            if let href = Optional(attr(el, "href")), let p = intParam(href, "page"), p > result { result = p }
        }
        return result
    }

    // MARK: - 帖子消息 notice.php?filter=threads

    static func parseNotices(_ html: String) -> [PostNoticeItem] {
        guard let doc = try? SwiftSoup.parse(html),
              let feed = first(doc, "ul.feed"),
              let lis = try? feed.select("li") else {
            return []
        }
        var result: [PostNoticeItem] = []
        for li in lis {
            guard let root = first(li, "div") else { continue }
            let cls = attr(root, "class")
            let kind: PostNoticeKind
            if cls.contains("f_thread") {
                kind = .threadReply
            } else if cls.contains("f_quote") {
                kind = .quote
            } else if cls.contains("f_reply") {
                kind = .reply
            } else if cls.contains("f_manage") || cls.contains("f_buddy") {
                kind = .system
            } else {
                continue
            }

            var title = ""
            var author = ""
            var tid: Int?
            var pid: Int?
            if let anchors = try? root.select("a") {
                for a in anchors {
                    let href = attr(a, "href")
                    let text = clean(string(a))
                    if href.contains("space.php") {
                        if author.isEmpty { author = text }
                    } else if href.contains("viewthread.php") {
                        if title.isEmpty { title = text }
                        if tid == nil { tid = intParam(href, "tid") }
                        if pid == nil { pid = intParam(href, "pid") }
                    } else if href.contains("redirect.php") {
                        if let ptid = intParam(href, "ptid") { tid = ptid }
                        if let t = intParam(href, "tid"), tid == nil { tid = t }
                        if let p = intParam(href, "pid"), pid == nil { pid = p }
                        if title.isEmpty, !text.isEmpty { title = text }
                    }
                }
            }

            var info = ""
            if kind == .threadReply {
                let raw = string(root)
                let phrase = raw.contains("关注的主题") ? "回复了您关注的主题" : "回复了您的帖子"
                info = author.isEmpty ? phrase : "\(author) \(phrase)"
            } else if kind == .reply || kind == .quote {
                if let dds = try? root.select(".summary dd") {
                    var idx = 0
                    for dd in dds {
                        if idx == 1 { info = clean(string(dd)) }
                        idx += 1
                    }
                }
                if info.isEmpty {
                    info = clean(string(first(root, ".summary")))
                }
            } else {
                info = clean(string(root))
            }
            if info.isEmpty { info = kind.displayName }

            var time = ""
            if let em = first(root, "em") {
                time = string(em)
            }

            var isNew = false
            if let imgs = try? root.select("img") {
                for img in imgs {
                    let src = attr(img, "src")
                    if src.contains("notice_newpm") || src.contains("notice_new") {
                        isNew = true
                        break
                    }
                }
            }

            if title.isEmpty { title = "帖子消息" }
            // 无 tid 的系统通知也保留展示，但不可点击
            result.append(PostNoticeItem(
                kind: kind,
                title: title,
                info: info,
                author: author,
                tid: tid,
                pid: pid,
                time: time,
                isNew: isNew
            ))
        }
        return result
    }

    // MARK: - 我的帖子 my.php?item=threads

    static func parseMyThreads(_ html: String, page: Int) -> MyContentPage {
        guard let doc = try? SwiftSoup.parse(html) else { return MyContentPage(items: [], hasMore: false) }
        let maxP = maxPage(in: doc)
        var items: [MyContentItem] = []
        if let rows = try? doc.select("table.datatable tr") {
            for row in rows {
                guard let th = first(row, "th") else { continue }
                guard let link = first(th, "a") else { continue }
                let href = attr(link, "href")
                guard href.contains("viewthread.php") else { continue }
                guard let tid = intParam(href, "tid") else { continue }
                let title = clean(string(link))
                var time = ""
                if let lastpost = first(row, "td.lastpost") {
                    if let em = first(lastpost, "em") {
                        time = string(em)
                    }
                    if time.isEmpty { time = string(lastpost) }
                }
                let forum = string(first(row, "td.forum"))
                items.append(MyContentItem(
                    tid: tid,
                    pid: nil,
                    title: title.isEmpty ? "帖子 \(tid)" : title,
                    replyText: nil,
                    time: time,
                    forumName: forum.isEmpty ? nil : forum
                ))
            }
        }
        return MyContentPage(items: items, hasMore: page < maxP)
    }

    // MARK: - 我的回复 my.php?item=posts

    static func parseMyReplies(_ html: String, page: Int) -> MyContentPage {
        guard let doc = try? SwiftSoup.parse(html) else { return MyContentPage(items: [], hasMore: false) }
        let maxP = maxPage(in: doc)
        var items: [MyContentItem] = []
        var pending: MyContentItem?
        if let rows = try? doc.select("table.datatable tr") {
            for row in rows {
                let th = first(row, "th")
                let headerLink = (th != nil) ? first(th!, "a") : nil
                let href = attr(headerLink, "href")
                let isHeader = href.contains("redirect.php") || href.contains("viewthread.php")
                if isHeader, let link = headerLink {
                    if let old = pending { items.append(old) }
                    let tid = intParam(href, "ptid") ?? intParam(href, "tid")
                    let pid = intParam(href, "pid")
                    let title = clean(string(link))
                    var time = ""
                    if let lastpost = first(row, "td.lastpost") {
                        if let em = first(lastpost, "em") {
                            time = string(em)
                        }
                        if time.isEmpty { time = string(lastpost) }
                    }
                    let forum = string(first(row, "td.forum"))
                    pending = MyContentItem(
                        tid: tid,
                        pid: pid,
                        title: title.isEmpty ? "帖子 \(tid ?? 0)" : title,
                        replyText: nil,
                        time: time,
                        forumName: forum.isEmpty ? nil : forum
                    )
                } else if let old = pending {
                    // 紧邻 header 的正文行：th.lighttxt 是回复内容片段
                    let bodyCell = first(row, "th.lighttxt") ?? first(row, "th")
                    let snippet = clean(string(bodyCell))
                    if !snippet.isEmpty {
                        items.append(MyContentItem(
                            tid: old.tid,
                            pid: old.pid,
                            title: old.title,
                            replyText: snippet,
                            time: old.time,
                            forumName: old.forumName
                        ))
                        pending = nil
                    }
                }
            }
        }
        if let old = pending { items.append(old) }
        return MyContentPage(items: items, hasMore: page < maxP)
    }

    // MARK: - 我的收藏 my.php?item=favorites&type=thread

    /// 解析论坛「我的收藏」主题列表（与 NG SimpleListParser.parseFavorites 对应）。
    static func parseMyFavorites(_ html: String, page: Int) -> MyContentPage {
        guard let doc = try? SwiftSoup.parse(html) else { return MyContentPage(items: [], hasMore: false) }
        let maxP = maxPage(in: doc)
        var items: [MyContentItem] = []
        if let rows = try? doc.select("table.datatable tr") {
            for row in rows {
                guard let th = first(row, "th") else { continue }
                guard let link = first(th, "a") else { continue }
                let href = attr(link, "href")
                guard href.contains("viewthread.php") else { continue }
                guard let tid = intParam(href, "tid") else { continue }
                let title = clean(string(link))
                var time = ""
                if let lastpost = first(row, "td.lastpost") {
                    if let em = first(lastpost, "em") {
                        time = string(em)
                    }
                    if time.isEmpty { time = string(lastpost) }
                }
                let forum = string(first(row, "td.forum"))
                items.append(MyContentItem(
                    tid: tid,
                    pid: nil,
                    title: title.isEmpty ? "帖子 \(tid)" : title,
                    replyText: nil,
                    time: time,
                    forumName: forum.isEmpty ? nil : forum
                ))
            }
        }
        return MyContentPage(items: items, hasMore: page < maxP)
    }

    /// 解析 my.php?item=favorites&action=add/remove&inajax=1 返回的 XML/HTML 提示文案。
    static func parseFavoriteActionMessage(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return clean(text)
    }
}
