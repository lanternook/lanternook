import Foundation
import SwiftSoup

/// Swift port of `hipda-next-ng/core-parser/.../ThreadDetailParser.kt`.
///
/// Parses a Discuz! 7.2 `viewthread.php` page into immutable models (`ThreadDetailPage`,
/// `PostFloor`, `ContentBlock`, `InlineSpan`). The structure and function names follow the
/// Kotlin original so upstream fixes can be diffed/ported easily.
///
/// Linux-compilable: only Foundation + SwiftSoup are used here (no UIKit).
enum ThreadDetailParser {

    // MARK: - Constants (keep aligned with Kotlin original)

    static let noticeContentNotFound = "[[!!找不到帖子内容，可能是该帖被管理员或版主屏蔽!!]]"
    static let noticeEmptyContent = "[[无内容]]"
    static let noticeUnparsedImgPrefix = "[[ERROR:UNPARSED IMG:"

    static let smallImageWinKey = "win"
    static let smallImageWinPath = "attachments/day_140621/1406211752793e731a4fec8f7b.png"

    private static let smiliesPathMarker = "images/smilies/"
    private static let oldForumDomain = ".hi-pda.com"
    private static let newForumDomain = ".4d4y.com"
    private static let postIdPrefix = "post_"

    private static let domain = "(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.){1,126}[a-z]{2,63}"
    private static let emailPrefix = "[a-z0-9_%+-][a-z0-9._%+-]{0,63}@"
    private static let urlRegex = RegexMatcher(
        "(?<![a-z0-9_./@%+-])(?:(" + emailPrefix + ")" + domain
            + "|(?:https?://|(?<!:)//)?" + domain + "(?::[0-9]{1,5})?)"
            + "(?![a-z0-9_@%-]|\\.[a-z0-9-]|:[0-9])",
        options: [.caseInsensitive]
    )
    private static let safeCssIdRegex = RegexMatcher("^[A-Za-z0-9_-]+$")
    private static let quotedArgRegex = RegexMatcher("'([^']+)'")
    private static let quoteMetaTrailingBBCodeRegex = RegexMatcher(
        "(?:\\s*(?:\\[/?(?:img|url)(?:=[^\\]]*)?\\]|https?://\\S*images/common/back\\.gif))+\\s*$",
        options: [.caseInsensitive]
    )
    private static let numericEntityInPollRegex = RegexMatcher("&#(?:([0-9]+)|[xX]([0-9a-fA-F]+));")
    private static let attachMarkerRegex = try! NSRegularExpression(
        pattern: "\\[(?:attach|attachimg)\\]\\s*(\\d+)\\s*\\[/(?:attach|attachimg)\\]",
        options: [.caseInsensitive]
    )
    private static let downloadCountRegex = try! NSRegularExpression(
        pattern: "下载次数\\s*[:：]?\\s*(\\d+)"
    )

    // MARK: - DOM helper shims

    private static func attr(_ el: Element, _ key: String) -> String {
        return (try? el.attr(key)) ?? ""
    }

    private static func text(_ el: Element) -> String {
        return (try? el.text()) ?? ""
    }

    private static func html(_ el: Element) -> String {
        return (try? el.html()) ?? ""
    }

    private static func selectArray(_ el: Element, _ css: String) -> [Element] {
        return (try? el.select(css))?.array() ?? []
    }

    private static func firstMatch(_ el: Element, _ css: String) -> Element? {
        return selectArray(el, css).first
    }

    private static func cloneElement(_ el: Element) -> Element {
        if let copied = el.copy(with: nil) as? Element {
            return copied
        }
        // Fallback: re-parse outerHtml.
        if let outer = try? el.outerHtml(), let doc = try? SwiftSoup.parse(outer),
           let body = doc.body(), let first = body.children().first() {
            return first
        }
        return el
    }

    /// 模拟 jsoup `Element.wholeText()`：保留原始空白，`<br>` 记为 `\n`。
    private static func wholeText(_ node: Node) -> String {
        if let textNode = node as? TextNode {
            return textNode.getWholeText()
        }
        if let element = node as? Element, element.nodeName().lowercased() == "br" {
            return "\n"
        }
        var result = ""
        for child in node.getChildNodes() {
            result += wholeText(child)
        }
        return result
    }

    private static func nonEmptyRaw(_ value: String) -> String? {
        return value.isEmpty ? nil : value
    }

    private static func nonEmptyTrimmed(_ value: String) -> String? {
        let trimmed = value.discuzTrimmed
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Entry points

    /// 解析完整页面 HTML。
    static func parse(
        html: String,
        tid: String? = nil,
        avatarBaseUrl: String? = nil,
        forumBaseUrl: String? = nil
    ) -> ThreadDetailPage {
        guard let doc = try? SwiftSoup.parse(html) else {
            return ThreadDetailPage(
                tid: tid, fid: 0, title: "", page: 1, lastPage: 1, floors: [], hasPostList: false
            )
        }
        return parse(doc: doc, tid: tid, avatarBaseUrl: avatarBaseUrl, forumBaseUrl: forumBaseUrl)
    }

    /// 解析已构建的 SwiftSoup Document。
    static func parse(
        doc: Document,
        tid: String? = nil,
        avatarBaseUrl: String? = nil,
        forumBaseUrl: String? = nil
    ) -> ThreadDetailPage {
        let (page, lastPage) = parsePagination(doc)
        let resolvedTid = resolveTid(doc, tid)
        let (fid, title) = parseNavAndTitle(doc)

        let postListElements = selectArray(doc, "div#wrap div#postlist")
        if postListElements.count != 1 {
            return ThreadDetailPage(
                tid: resolvedTid, fid: fid, title: title, page: page, lastPage: lastPage,
                floors: [], hasPostList: false
            )
        }
        let postListEl = postListElements[0]
        let postChildren = postListEl.children().array()
        var floors: [PostFloor] = []
        floors.reserveCapacity(postChildren.count)

        for postEl in postChildren {
            let rawId = attr(postEl, "id")
            if !rawId.hasPrefix(postIdPrefix) || rawId.count <= postIdPrefix.count {
                continue
            }
            let postId = String(rawId.dropFirst(postIdPrefix.count))

            guard let timeEl = firstMatch(
                postEl,
                "table tbody tr td.postcontent div.postinfo div.posterinfo div.authorinfo em"
            ) else {
                continue
            }
            let timePost = normalizeTimePost(text(timeEl))

            guard let floorEl = firstMatch(
                postEl,
                "table tbody tr td.postcontent div.postinfo strong a em"
            ) else {
                continue
            }
            let floorText = text(floorEl).discuzTrimmed
            let floorNumber = DiscuzUrlHelper.parseIntOrZero(floorText)

            let isWarned = selectArray(
                postEl,
                "table tbody tr td.postcontent span.postratings a"
            ).contains { attr($0, "href").contains("viewwarning") }

            guard let authorAnchor = firstMatch(
                postEl,
                "table tbody tr td.postauthor div.postinfo a"
            ) else {
                continue
            }
            let uidUrl = attr(authorAnchor, "href")
            let uidCandidate = DiscuzUrlHelper.extractQueryParam(uidUrl, "uid")
                ?? nonEmptyRaw(DiscuzUrlHelper.middleString(uidUrl, "uid=", "&"))
            guard let uid = uidCandidate else {
                continue
            }
            let author = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(authorAnchor))
            let avatarUrl = DiscuzUrlHelper.avatarUrlForUid(uid, avatarBaseUrl)

            let signature: String? = {
                guard let sigEl = firstMatch(postEl, "td.postbottom > div.signatures") else {
                    return nil
                }
                let raw = text(sigEl).discuzTrimmed
                guard !raw.isEmpty else { return nil }
                return DiscuzTextDecoder.decodeDoubleEscapedEntities(raw)
            }()

            let floorParsed = parseFloorBodyAndPoll(
                doc: doc,
                postEl: postEl,
                isFirstFloor: floorNumber == 1,
                forumBaseUrl: forumBaseUrl
            )

            floors.append(
                PostFloor(
                    postId: postId,
                    floor: floorNumber,
                    page: page,
                    uid: uid,
                    author: author,
                    avatarUrl: avatarUrl,
                    timePost: timePost,
                    isWarned: isWarned,
                    postStatus: floorParsed.postStatus,
                    signature: signature,
                    poll: floorParsed.poll,
                    blocks: floorParsed.blocks
                )
            )
        }

        return ThreadDetailPage(
            tid: resolvedTid,
            fid: fid,
            title: title,
            page: page,
            lastPage: lastPage,
            floors: floors,
            hasPostList: true
        )
    }

    /// 将 Discuz! 表情图片路径归一化为 EmojiMap 键（如 `default_smile`）。
    static func normalizeSmileyKey(_ rawSrc: String) -> String? {
        if rawSrc.discuzIsBlank { return nil }
        let cleaned = rawSrc.discuzTrimmed.discuzBefore("?").discuzBefore("#")
        guard let markerRange = cleaned.range(
            of: smiliesPathMarker,
            options: [.caseInsensitive]
        ) else {
            return nil
        }
        let relative = String(cleaned[markerRange.upperBound...]).discuzTrimStartSlash()
        if relative.isEmpty || relative.contains("..") { return nil }
        let dotIdx = relative.lastIndex(of: ".")
        let slashIdx = relative.lastIndex(of: "/")
        let withoutExt: String
        if let dot = dotIdx, let slash = slashIdx {
            withoutExt = dot > slash ? String(relative[..<dot]) : relative
        } else if let dot = dotIdx {
            withoutExt = String(relative[..<dot])
        } else {
            withoutExt = relative
        }
        var key = withoutExt.replacingOccurrences(of: "/", with: "_").lowercased()
        while key.hasPrefix("_") { key.removeFirst() }
        while key.hasSuffix("_") { key.removeLast() }
        return key.isEmpty ? nil : key
    }

    /// 解析文件大小文本：支持 Bytes / KB / MB；无法解析返回 -1。
    static func parseSizeText(_ sizeText: String?) -> Int64 {
        let normalized = (sizeText ?? "").discuzTrimmed.uppercased()
        if normalized.isEmpty { return -1 }
        if normalized.hasSuffix("KB") {
            let raw = String(normalized.dropLast(2)).discuzTrimmed
            guard let value = Double(raw), value.isFinite, value >= 0 else { return -1 }
            return Int64((value * 1024.0).rounded())
        }
        if normalized.hasSuffix("MB") {
            let raw = String(normalized.dropLast(2)).discuzTrimmed
            guard let value = Double(raw), value.isFinite, value >= 0 else { return -1 }
            return Int64((value * 1024.0 * 1024.0).rounded())
        }
        if normalized.hasSuffix("BYTES") {
            let raw = String(normalized.dropLast(5)).discuzTrimmed
            guard let value = Int64(raw), value >= 0 else { return -1 }
            return value
        }
        return -1
    }

    // MARK: - Poll (floor 1)

    static func parsePoll(_ pollContainer: Element) -> ThreadPoll? {
        let pollInfoEl = firstMatch(pollContainer, "div.pollinfo")
        var rows = selectArray(pollContainer, "div.pollchart > table > tbody > tr")
        if rows.isEmpty {
            rows = selectArray(pollContainer, "div.pollchart table tbody tr")
        }
        if pollInfoEl == nil && rows.isEmpty {
            return nil
        }

        var titleHtml = ""
        var titleText = ""
        if let pollInfoEl = pollInfoEl {
            let clonedInfo = cloneElement(pollInfoEl)
            for anchor in selectArray(clonedInfo, "a") {
                try? anchor.remove()
            }
            titleHtml = DiscuzTextDecoder.decodeDoubleEscapedEntities(html(clonedInfo))
            titleText = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(clonedInfo)).discuzTrimmed
        }

        let timerEl = firstMatch(pollContainer, "p.polltimer")
        let timerHtml: String? = {
            guard let timerEl = timerEl else { return nil }
            let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(html(timerEl))
            return decoded.isEmpty ? nil : decoded
        }()
        let timerText: String? = {
            guard let timerEl = timerEl else { return nil }
            let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(timerEl)).discuzTrimmed
            return decoded.isEmpty ? nil : decoded
        }()

        let formhash: String? = {
            guard let input = firstMatch(pollContainer, "input[name=formhash]") else { return nil }
            let value = attr(input, "value").discuzTrimmed
            return value.isEmpty ? nil : value
        }()

        var maxChoices = 1
        let infoText = pollInfoEl.map { text($0).discuzTrimmed } ?? ""
        if infoText.hasPrefix("多选投票") {
            let parsedMax = DiscuzUrlHelper.parseIntOrZero(
                DiscuzUrlHelper.middleString(infoText, "最多可选", "项")
            )
            if parsedMax > 1 { maxChoices = parsedMax }
        }

        var options: [PollOption] = []
        var lastRowConsumed = false
        for row in rows {
            let checkEl = firstMatch(row, "td.selector input")
            let textEl = firstMatch(row, "td.polloption label") ?? firstMatch(row, "td.polloption")
            if let textEl = textEl {
                let optionId: String? = {
                    guard let checkEl = checkEl else { return nil }
                    let value = attr(checkEl, "value").discuzTrimmed
                    return value.isEmpty ? nil : value
                }()
                let textValue = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(textEl))
                options.append(PollOption(optionId: optionId, text: textValue, ratesText: nil))
                lastRowConsumed = true
            } else {
                let hasButton = !selectArray(row, "button").isEmpty
                let tds = selectArray(row, "td")
                let ratesTdEl = tds.last
                let canAttachRates = !hasButton
                    && !options.isEmpty
                    && options[options.count - 1].ratesText == nil
                    && ratesTdEl != nil
                    && !selectArray(ratesTdEl!, "em").isEmpty
                if canAttachRates, let ratesTdEl = ratesTdEl {
                    let rates = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(ratesTdEl)).discuzTrimmed
                    let last = options[options.count - 1]
                    options[options.count - 1] = PollOption(
                        optionId: last.optionId,
                        text: last.text,
                        ratesText: rates.isEmpty ? nil : rates
                    )
                    lastRowConsumed = true
                } else {
                    lastRowConsumed = false
                }
            }
        }

        var footer: String? = nil
        if let lastRow = rows.last, !lastRowConsumed {
            let tds = selectArray(lastRow, "td")
            if let lastTd = tds.last {
                let clonedTd = cloneElement(lastTd)
                for button in selectArray(clonedTd, "button") {
                    try? button.remove()
                }
                let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(clonedTd)).discuzTrimmed
                footer = decoded.isEmpty ? nil : decoded
            }
        }

        return ThreadPoll(
            titleHtml: titleHtml,
            timerHtml: timerHtml,
            formhash: formhash,
            maxChoices: maxChoices,
            options: options,
            footer: footer,
            titleText: titleText,
            timerText: timerText
        )
    }

    // MARK: - Content blocks

    /// 独立解析 `td.t_msgfont` 正文 DOM 为不可变 `ContentBlock` 列表（不修改 DOM）。
    static func parseContentBlocks(
        postMessageEl: Element,
        forumBaseUrl: String? = nil,
        ignoredElements: Set<ObjectIdentifier> = []
    ) -> [ContentBlock] {
        if postMessageEl.childNodeSize() == 0 {
            return [.notice(noticeEmptyContent)]
        }
        var skippedNodes = ignoredElements
        let builder = BlockListBuilder()
        var stack: [TraversalFrame] = []
        pushChildrenReversed(&stack, postMessageEl, .plain)

        while let frame = stack.popLast() {
            let node = frame.node
            if skippedNodes.contains(ObjectIdentifier(node)) { continue }
            if let childFormat = processNode(
                node: node,
                inheritedFormat: frame.format,
                builder: builder,
                skippedNodes: &skippedNodes,
                forumBaseUrl: forumBaseUrl
            ), node.childNodeSize() > 0 {
                pushChildrenReversed(&stack, node, childFormat)
            }
        }
        return builder.build()
    }

    // MARK: - Page-level helpers

    private static func parsePagination(_ doc: Document) -> (Int, Int) {
        guard let pagesEl = firstMatch(doc, "div#wrap div.forumcontrol div.pages") else {
            return (1, 1)
        }
        var page = 1
        var lastPage = 1
        for child in pagesEl.children().array() {
            let number = DiscuzUrlHelper.extractFirstIntOrZero(text(child))
            if number > lastPage { lastPage = number }
            if child.nodeName() == "strong" && number > 0 { page = number }
        }
        return (page, lastPage)
    }

    private static func resolveTid(_ doc: Document, _ providedTid: String?) -> String? {
        if let provided = providedTid {
            return isAllDigits(provided) ? provided : nil
        }
        if let input = firstMatch(doc, "input[name=tid]") {
            let value = attr(input, "value").discuzTrimmed
            if !value.isEmpty && isAllDigits(value) {
                return value
            }
        }
        for anchor in selectArray(doc, "div#wrap a[href]") {
            let href = attr(anchor, "href")
            var candidate: String? = nil
            if href.contains("viewthread.php") || href.contains("post.php") {
                candidate = DiscuzUrlHelper.extractQueryParam(href, "tid")
            } else if href.contains("redirect.php") {
                candidate = DiscuzUrlHelper.extractQueryParam(href, "ptid")
                    ?? DiscuzUrlHelper.extractQueryParam(href, "tid")
            }
            if let candidate = candidate, !candidate.isEmpty, isAllDigits(candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func isAllDigits(_ value: String) -> Bool {
        return !value.isEmpty && value.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    private static func parseNavAndTitle(_ doc: Document) -> (Int, String) {
        var fid = 0
        var title = ""
        if let navEl = firstMatch(doc, "div#nav") {
            for link in selectArray(navEl, "a") {
                let href = attr(link, "href")
                if let fidRange = href.range(of: "fid="), fidRange.lowerBound > href.startIndex {
                    let rawFid = DiscuzUrlHelper.extractQueryParam(href, "fid")
                        ?? DiscuzUrlHelper.middleString(href, "fid=", "&")
                    fid = DiscuzUrlHelper.parseIntOrZero(rawFid)
                    break
                }
            }
            let clonedNav = cloneElement(navEl)
            for anchor in selectArray(clonedNav, "a") {
                try? anchor.remove()
            }
            let cleaned = text(clonedNav).replacingOccurrences(of: "»", with: "").discuzTrimmed
            title = DiscuzTextDecoder.decodeDoubleEscapedEntities(cleaned)
        }
        if title.isEmpty, let threadTitleEl = firstMatch(doc, "div#threadtitle") {
            let clonedTitle = cloneElement(threadTitleEl)
            for anchor in selectArray(clonedTitle, "a") {
                try? anchor.remove()
            }
            title = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(clonedTitle).discuzTrimmed)
        }
        return (fid, title)
    }

    private static func computePostsPerPageEstimate(
        page: Int, lastPage: Int, postCountInPage: Int, firstFloor: Int
    ) -> Int? {
        if page == 1 && lastPage > 1 && postCountInPage > 0 {
            return postCountInPage
        }
        if page > 1 && firstFloor > 1 {
            let value = (firstFloor - 1) / (page - 1)
            return value > 0 ? value : nil
        }
        return nil
    }

    private static func normalizeTimePost(_ rawTime: String) -> String {
        let trimmed = rawTime.discuzTrimmed
        if trimmed.hasPrefix("发表于 ") {
            return String(trimmed.dropFirst(4))
        }
        if trimmed.hasPrefix("发表于") {
            return String(trimmed.dropFirst(3)).discuzTrimStartSpace()
        }
        return trimmed
    }

    // MARK: - Floor body + poll + tail attachments

    private struct FloorBodyResult {
        let postStatus: String?
        let poll: ThreadPoll?
        let blocks: [ContentBlock]
    }

    private static func parseFloorBodyAndPoll(
        doc: Document,
        postEl: Element,
        isFirstFloor: Bool,
        forumBaseUrl: String?
    ) -> FloorBodyResult {
        var postMessageEl = firstMatch(
            postEl,
            "table tbody tr td.postcontent div.defaultpost div.postmessage div.t_msgfontfix table tbody tr td.t_msgfont"
        )

        if postMessageEl == nil {
            if let lockedEl = firstMatch(
                postEl,
                "table tbody tr td.postcontent div.defaultpost div.postmessage div.locked"
            ) {
                let notice = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(lockedEl))
                return FloorBodyResult(
                    postStatus: nil, poll: nil, blocks: [.notice(notice)]
                )
            }
        }

        var ignoredNodes = Set<ObjectIdentifier>()
        var poll: ThreadPoll? = nil

        if isFirstFloor {
            if let pollFormEl = firstMatch(postEl, "form#poll") ?? firstMatch(doc, "form#poll") {
                poll = parsePoll(pollFormEl)
                ignoredNodes.insert(ObjectIdentifier(pollFormEl))
            } else if let specialMsgContainer = firstMatch(
                postEl,
                "table tbody tr td.postcontent div.defaultpost div.postmessage"
            ) {
                let hasPollInfo = firstMatch(specialMsgContainer, "div.pollinfo") != nil
                let hasPollChart = firstMatch(specialMsgContainer, "div.pollchart") != nil
                if hasPollInfo || hasPollChart {
                    poll = parsePoll(specialMsgContainer)
                    var pollElements: [Element] = []
                    pollElements += selectArray(specialMsgContainer, "div.pollinfo")
                    pollElements += selectArray(specialMsgContainer, "p.polltimer")
                    pollElements += selectArray(specialMsgContainer, "div.pollchart")
                    for el in pollElements {
                        ignoredNodes.insert(ObjectIdentifier(el))
                    }
                }
            }
        }

        if postMessageEl == nil {
            postMessageEl = firstMatch(
                postEl,
                "table tbody tr td.postcontent div.defaultpost div.postmessage div.specialmsg table tbody tr td.t_msgfont"
            )
        }

        guard let messageEl = postMessageEl else {
            return FloorBodyResult(
                postStatus: nil, poll: poll, blocks: [.notice(noticeContentNotFound)]
            )
        }

        if messageEl.childNodeSize() == 0 {
            return FloorBodyResult(
                postStatus: nil, poll: poll, blocks: [.notice(noticeEmptyContent)]
            )
        }

        var postStatus: String? = nil
        if let firstPostStatusEl = firstMatch(messageEl, "i.pstatus") {
            let value = text(firstPostStatusEl).discuzTrimmed
            if !value.isEmpty {
                postStatus = DiscuzTextDecoder.decodeDoubleEscapedEntities(value)
            }
            ignoredNodes.insert(ObjectIdentifier(firstPostStatusEl))
        }

        var blocks = parseContentBlocks(
            postMessageEl: messageEl,
            forumBaseUrl: forumBaseUrl,
            ignoredElements: ignoredNodes
        )

        // 文末图片附件：div.postattachlist dl.attachimg
        let attachImgLists = selectArray(
            postEl,
            "table tbody tr td.postcontent div.defaultpost div.postmessage div.postattachlist dl.attachimg"
        )
        var tailImages: [(aid: String?, block: ContentBlock)] = []
        var aidToImage: [String: ContentBlock] = [:]
        for dlEl in attachImgLists {
            var size: Int64 = 0
            if let sizeEm = firstMatch(dlEl, "em") {
                let sizeText = DiscuzUrlHelper.middleString(text(sizeEm), "(", ")")
                size = parseSizeText(sizeText)
            }
            let imgEl: Element? = firstMatch(dlEl, "img[id^=aimg], img[file]")
                ?? selectArray(dlEl, "img").first {
                    attr($0, "id").hasPrefix("aimg") || $0.hasAttr("file")
                }
                ?? selectArray(dlEl, "img").first
            guard let img = imgEl else { continue }
            let block = buildInternalImage(img, size: size, forumBaseUrl: forumBaseUrl)
            let aid = attachmentAid(imgEl: img, dlEl: dlEl)
            tailImages.append((aid: aid, block: block))
            if let aid = aid { aidToImage[aid] = block }
        }

        // 正文中可能保留 [attach]6193834[/attach] 原生标记：把对应图片移动到标记所在位置并去掉裸标记
        let spliced = spliceAttachMarkers(in: blocks, aidToImage: aidToImage)
        blocks = spliced.blocks
        let usedAids = spliced.usedAids
        for item in tailImages {
            if let aid = item.aid, usedAids.contains(aid) { continue }
            blocks.append(item.block)
        }

        // 文末普通附件：dl.t_attachlist p.attachname
        let attachmentNames = selectArray(postEl, "dl.t_attachlist p.attachname")
        for attachEl in attachmentNames {
            guard let linkEl = firstMatch(attachEl, "a[href]") else { continue }
            let href = attr(linkEl, "href")
            if href.hasPrefix("attachment.php?") {
                let clonedAttach = cloneElement(attachEl)
                for anchor in selectArray(clonedAttach, "a[href]") {
                    if attr(anchor, "href").contains("attachment.php?") {
                        try? anchor.remove()
                    }
                }
                // Discuz 7.2 会把下载次数/时间放在 p.attachname 内隐藏的 attach_popup 弹层里
                for popup in selectArray(clonedAttach, "div.attach_popup, div.t_attach") {
                    try? popup.remove()
                }
                var desc = normalizedAttachmentDescription(
                    DiscuzTextDecoder.decodeDoubleEscapedEntities(text(clonedAttach))
                )
                // 下载次数可能在隐藏弹层或 dl.t_attachlist 的其它节点里
                var countSource = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(attachEl))
                if let parent = attachEl.parent() {
                    countSource += " " + DiscuzTextDecoder.decodeDoubleEscapedEntities(text(parent))
                }
                if let downloads = downloadCountText(in: countSource),
                   !(desc ?? "").contains("下载次数") {
                    desc = desc == nil ? downloads : "\(desc!), \(downloads)"
                }
                let title = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(linkEl))
                blocks.append(
                    .attachment(
                        url: DiscuzUrlHelper.resolveForumUrl(href, forumBaseUrl),
                        title: title,
                        description: desc
                    )
                )
            }
        }

        return FloorBodyResult(postStatus: postStatus, poll: poll, blocks: blocks)
    }

    // MARK: - Iterative DOM node parsing

    private struct TraversalFrame {
        let node: Node
        let format: TextFormat
    }

    private static func pushChildrenReversed(
        _ stack: inout [TraversalFrame], _ parent: Node, _ format: TextFormat
    ) {
        if parent.childNodeSize() == 0 { return }
        for idx in stride(from: parent.childNodeSize() - 1, through: 0, by: -1) {
            stack.append(TraversalFrame(node: parent.childNode(idx), format: format))
        }
    }

    private static func processNode(
        node: Node,
        inheritedFormat: TextFormat,
        builder: BlockListBuilder,
        skippedNodes: inout Set<ObjectIdentifier>,
        forumBaseUrl: String?
    ) -> TextFormat? {
        let name = node.nodeName()
        switch name {
        case "i":
            var f = inheritedFormat; f.italic = true; return f
        case "u":
            var f = inheritedFormat; f.underline = true; return f
        case "strike":
            var f = inheritedFormat; f.strikethrough = true; return f
        case "b":
            var f = inheritedFormat; f.bold = true; return f
        case "em", "ol", "ul", "hr", "blockquote":
            return inheritedFormat
        case "font":
            guard let fontEl = node as? Element else { return inheritedFormat }
            let isSmall = attr(fontEl, "size").discuzTrimmed == "1"
            let colorAttr = attr(fontEl, "color").discuzTrimmed
            var f = inheritedFormat
            f.smallFont = f.smallFont || isSmall
            if !colorAttr.isEmpty { f.rawColor = colorAttr }
            return f
        case "strong":
            guard let strongEl = node as? Element else { return nil }
            return processStrongElement(strongEl, inheritedFormat, builder)
        case "#text":
            if let textNode = node as? TextNode {
                processTextNode(textNode, inheritedFormat, builder)
            }
            return nil
        case "li":
            builder.addLineBreakIfPendingContent()
            return inheritedFormat
        case "br":
            builder.addLineBreak()
            return nil
        case "p":
            if let pEl = node as? Element, pEl.hasClass("imgtitle") { return nil }
            return inheritedFormat
        case "img":
            if let imgEl = node as? Element {
                processImageElement(imgEl, builder, forumBaseUrl)
            }
            return nil
        case "span":
            guard let spanEl = node as? Element else { return nil }
            return processSpanElement(spanEl, inheritedFormat, builder, &skippedNodes, forumBaseUrl)
        case "a":
            guard let anchorEl = node as? Element else { return nil }
            return processAnchorElement(anchorEl, inheritedFormat, builder, forumBaseUrl)
        case "div":
            guard let divEl = node as? Element else { return inheritedFormat }
            return processDivElement(divEl, inheritedFormat, builder)
        case "table", "tbody", "thead", "tfoot", "dl", "dt", "dd":
            return inheritedFormat
        case "tr":
            builder.addLineBreak()
            return inheritedFormat
        case "td", "th":
            builder.markInlineSpace(.plain)
            return inheritedFormat
        case "script", "#data":
            processVideoScriptNode(node, builder)
            return nil
        case "#comment":
            return nil
        default:
            return nil
        }
    }

    private static func processStrongElement(
        _ strongEl: Element,
        _ inheritedFormat: TextFormat,
        _ builder: BlockListBuilder
    ) -> TextFormat? {
        let rawText = text(strongEl)
        if let floorLink = firstMatch(strongEl, "a[href]"),
           rawText.hasPrefix("回复 "), rawText.contains("#") {
            let href = attr(floorLink, "href")
            let postId = DiscuzUrlHelper.extractQueryParam(href, "pid")
                ?? nonEmptyRaw(DiscuzUrlHelper.middleString(href, "pid=", "&"))
            let tid = DiscuzUrlHelper.extractQueryParam(href, "ptid")
                ?? nonEmptyRaw(DiscuzUrlHelper.middleString(href, "ptid=", "&"))
            let floor = DiscuzUrlHelper.extractFirstIntOrZero(rawText.discuzBefore("#"))
            let author = DiscuzTextDecoder.decodeDoubleEscapedEntities(
                rawText.discuzAfterLast("#").discuzTrimmed
            )
            if !author.isEmpty, DiscuzUrlHelper.isValidId(postId), floor > 0, let postId = postId {
                builder.addBlock(
                    .goToFloor(
                        label: DiscuzTextDecoder.decodeDoubleEscapedEntities(rawText),
                        targetTid: tid,
                        targetPid: postId,
                        floor: floor,
                        author: author
                    )
                )
                return nil
            }
        }
        var f = inheritedFormat
        f.bold = true
        return f
    }

    // MARK: - Plain text link detection

    struct PlainTextLink {
        let start: Int  // UTF-16 offset, like Kotlin String index
        let value: String
        let isEmail: Bool
    }

    static func findPlainTextLinks(_ text: String) -> [PlainTextLink] {
        guard let matcher = urlRegex, let regex = Optional(matcher.regex) else { return [] }
        let ns = text as NSString
        var cursor = 0
        var results: [PlainTextLink] = []
        while cursor < ns.length {
            let searchRange = NSRange(location: cursor, length: ns.length - cursor)
            guard let match = regex.firstMatch(in: text, options: [], range: searchRange) else { break }
            let start = match.range.location
            let isEmail = match.range(at: 1).location != NSNotFound
            cursor = match.range.location + match.range.length
            if !isEmail && cursor < ns.length {
                let ch = ns.substring(with: NSRange(location: cursor, length: 1))
                if ch == "/" || ch == "?" || ch == "#" {
                    cursor = urlEnd(text, cursor)
                }
            }
            if cursor > ns.length { cursor = ns.length }
            let value = ns.substring(with: NSRange(location: start, length: cursor - start))
            results.append(PlainTextLink(start: start, value: value, isEmail: isEmail))
        }
        return results
    }

    private static func urlEnd(_ text: String, _ start: Int) -> Int {
        let ns = text as NSString
        var closers: [Character] = []
        var end = start
        var i = start
        while i < ns.length {
            let code = ns.character(at: i)
            if code >= 128 { break }
            let ch = Character(UnicodeScalar(UInt8(code)))
            switch ch {
            case "(":
                closers.append(")")
            case "[":
                closers.append("]")
            case ")", "]":
                if closers.popLast() != ch { return end }
            case ".", ",", ";", ":", "!", "?":
                let remain = ns.substring(from: i + 1)
                let lowerPrefix = String(remain.prefix(8)).lowercased()
                if lowerPrefix.hasPrefix("https://") || lowerPrefix.hasPrefix("http://") {
                    return end
                }
                i += 1
                continue
            case "a"..."z", "A"..."Z", "0"..."9",
                 "-", "_", "~", "/", "%", "+", "#", "@", "&", "=", "$", "*":
                break
            default:
                return end
            }
            if closers.isEmpty { end = i + 1 }
            i += 1
        }
        return end
    }

    // MARK: - Attachment helpers

    /// 从附件图片 id（aimg_6193834）或所在 dl 的 id 中取 aid，用于匹配正文里的 [attach]6193834[/attach] 标记。
    private static func attachmentAid(imgEl: Element, dlEl: Element) -> String? {
        for candidate in [attr(imgEl, "id"), attr(dlEl, "id")] {
            let trimmed = candidate.discuzTrimmed
            if let range = trimmed.range(of: "aimg_") {
                let tail = String(trimmed[range.upperBound...])
                if !tail.isEmpty && tail.allSatisfy({ $0 >= "0" && $0 <= "9" }) { return tail }
            }
            if let range = trimmed.range(of: "attach_") {
                let tail = String(trimmed[range.upperBound...])
                if !tail.isEmpty && tail.allSatisfy({ $0 >= "0" && $0 <= "9" }) { return tail }
            }
        }
        return nil
    }

    private static func normalizedAttachmentDescription(_ raw: String) -> String? {
        let trimmed = raw.discuzTrimmed
        guard !trimmed.isEmpty else { return nil }
        let collapsed = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func downloadCountText(in raw: String) -> String? {
        let ns = raw as NSString
        guard let match = downloadCountRegex.firstMatch(in: raw, options: [], range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        let count = ns.substring(with: match.range(at: 1))
        return "下载次数: \(count)"
    }

    /// 把正文 text 块中的 [attach]aid[/attach] / [attachimg]aid[/attachimg] 替换为对应图片块，返回新块与已使用 aid。
    private static func spliceAttachMarkers(
        in blocks: [ContentBlock],
        aidToImage: [String: ContentBlock]
    ) -> (blocks: [ContentBlock], usedAids: Set<String>) {
        guard !aidToImage.isEmpty else {
            // 没有可匹配图片时也去掉裸 [attach] 标记，避免直接显示在正文里
            return (stripAttachMarkers(in: blocks), [])
        }
        var output: [ContentBlock] = []
        var usedAids = Set<String>()
        for block in blocks {
            guard case .text(let spans) = block else {
                output.append(block)
                continue
            }
            var currentSpans: [InlineSpan] = []
            func flush() {
                if !currentSpans.isEmpty {
                    output.append(.text(currentSpans))
                    currentSpans.removeAll()
                }
            }
            for span in spans {
                guard case .plain(let text, let format) = span else {
                    currentSpans.append(span)
                    continue
                }
                let ns = text as NSString
                let matches = attachMarkerRegex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
                if matches.isEmpty {
                    currentSpans.append(span)
                    continue
                }
                var cursor = 0
                for match in matches {
                    let range = match.range
                    if range.location > cursor {
                        let prefix = ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
                        if !prefix.isEmpty { currentSpans.append(.plain(text: prefix, format: format)) }
                    }
                    let aid = match.numberOfRanges > 1 ? ns.substring(with: match.range(at: 1)) : ""
                    flush()
                    if let imageBlock = aidToImage[aid] {
                        output.append(imageBlock)
                        usedAids.insert(aid)
                    }
                    cursor = range.location + range.length
                }
                if cursor < ns.length {
                    let suffix = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
                    if !suffix.isEmpty { currentSpans.append(.plain(text: suffix, format: format)) }
                }
            }
            flush()
        }
        return (output, usedAids)
    }

    private static func stripAttachMarkers(in blocks: [ContentBlock]) -> [ContentBlock] {
        var output: [ContentBlock] = []
        for block in blocks {
            guard case .text(let spans) = block else {
                output.append(block)
                continue
            }
            var newSpans: [InlineSpan] = []
            var changed = false
            for span in spans {
                guard case .plain(let text, let format) = span else {
                    newSpans.append(span)
                    continue
                }
                let ns = text as NSString
                let matches = attachMarkerRegex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
                if matches.isEmpty {
                    newSpans.append(span)
                    continue
                }
                changed = true
                var cursor = 0
                for match in matches {
                    let range = match.range
                    if range.location > cursor {
                        let prefix = ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
                        if !prefix.isEmpty { newSpans.append(.plain(text: prefix, format: format)) }
                    }
                    cursor = range.location + range.length
                }
                if cursor < ns.length {
                    let suffix = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
                    if !suffix.isEmpty { newSpans.append(.plain(text: suffix, format: format)) }
                }
            }
            if !newSpans.isEmpty {
                output.append(changed ? .text(newSpans) : block)
            }
        }
        return output
    }

    // MARK: - Node processors

    private static func processTextNode(
        _ textNode: TextNode,
        _ format: TextFormat,
        _ builder: BlockListBuilder
    ) {
        let raw = textNode.text()
        if raw.isEmpty { return }
        let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(raw)
        if decoded.discuzIsBlank {
            builder.markInlineSpace(format)
            return
        }

        let links = findPlainTextLinks(decoded)
        var lastPos = 0
        for link in links {
            if link.start > lastPos {
                let prefix = substringUTF16(decoded, lastPos, link.start)
                if !prefix.discuzIsBlank {
                    builder.addPlainText(prefix, format)
                } else if !prefix.isEmpty {
                    builder.markInlineSpace(format)
                }
            }
            let token = link.value
            if link.isEmail {
                builder.addSpan(.email(token))
            } else {
                let url = DiscuzUrlHelper.normalizeLinkUrl(token, isSmallFont: format.smallFont, forumBaseUrl: nil)
                builder.addSpan(.link(label: token, url: url, isSmallFont: format.smallFont))
            }
            lastPos = link.start + token.utf16.count
        }
        if lastPos < decoded.utf16.count {
            let tail = substringUTF16(decoded, lastPos, decoded.utf16.count)
            if !tail.discuzIsBlank {
                builder.addPlainText(tail, format)
            } else if !tail.isEmpty {
                builder.markInlineSpace(format)
            }
        }
    }

    private static func substringUTF16(_ text: String, _ start: Int, _ end: Int) -> String {
        if end <= start { return "" }
        guard let range = Range(NSRange(location: start, length: end - start), in: text) else {
            return ""
        }
        return String(text[range])
    }

    private static func processSpanElement(
        _ spanEl: Element,
        _ inheritedFormat: TextFormat,
        _ builder: BlockListBuilder,
        _ skippedNodes: inout Set<ObjectIdentifier>,
        _ forumBaseUrl: String?
    ) -> TextFormat? {
        var isInternalAttach = false
        for anchor in selectArray(spanEl, "a") {
            let href = attr(anchor, "href")
            if href.contains("attachment.php?") && !href.contains("nothumb=") {
                var descParts: [String] = []
                // 附件大小/下载次数可能位于 span 内部（anchor 之后）
                let clonedSpan = cloneElement(spanEl)
                for a in selectArray(clonedSpan, "a") {
                    if attr(a, "href").contains("attachment.php?") {
                        try? a.remove()
                    }
                }
                let inside = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(clonedSpan)).discuzTrimmed
                if !inside.isEmpty { descParts.append(inside) }
                var sibling = spanEl.nextSibling()
                while let current = sibling, skippedNodes.contains(ObjectIdentifier(current)) {
                    sibling = current.nextSibling()
                }
                if let textSibling = sibling as? TextNode {
                    let decoded = DiscuzTextDecoder.decodeDoubleEscapedEntities(textSibling.text()).discuzTrimmed
                    if !decoded.isEmpty { descParts.append(decoded) }
                    skippedNodes.insert(ObjectIdentifier(textSibling))
                }
                var desc = normalizedAttachmentDescription(descParts.joined(separator: " "))
                // Discuz 7.2 行内 [attach] 的下载次数在紧随其后的隐藏 div.t_attach 弹层里
                let aid = inlineAttachmentAid(spanEl: spanEl, href: href)
                if let popup = inlineAttachmentPopup(after: spanEl, matchingAid: aid),
                   let downloads = downloadCountText(in: text(popup)),
                   !(desc ?? "").contains("下载次数") {
                    desc = desc == nil ? downloads : "\(desc!), \(downloads)"
                }
                if let downloads = downloadCountText(in: text(spanEl)), !(desc ?? "").contains("下载次数") {
                    desc = desc == nil ? downloads : "\(desc!), \(downloads)"
                }
                builder.addBlock(
                    .attachment(
                        url: DiscuzUrlHelper.resolveForumUrl(href, forumBaseUrl),
                        title: DiscuzTextDecoder.decodeDoubleEscapedEntities(text(anchor)),
                        description: desc
                    )
                )
                isInternalAttach = true
            }
        }
        return isInternalAttach ? nil : inheritedFormat
    }

    private static func inlineAttachmentAid(spanEl: Element, href: String) -> String? {
        let spanId = attr(spanEl, "id").discuzTrimmed
        if spanId.hasPrefix("attach_") {
            let tail = String(spanId.dropFirst("attach_".count))
            if !tail.isEmpty { return tail }
        }
        if let range = href.range(of: "aid=") {
            let digits = href[range.upperBound...].prefix { $0 >= "0" && $0 <= "9" }
            if !digits.isEmpty { return String(digits) }
        }
        return nil
    }

    private static func inlineAttachmentPopup(after spanEl: Element, matchingAid aid: String?) -> Element? {
        var sibling = spanEl.nextSibling()
        var checked = 0
        while let current = sibling, checked < 12 {
            if let element = current as? Element {
                if element.hasClass("t_attach") {
                    if let aid = aid, !aid.isEmpty {
                        if attr(element, "id").contains(aid) { return element }
                    } else {
                        return element
                    }
                } else if element.nodeName() == "span" && attr(element, "id").hasPrefix("attach_") {
                    break
                } else if element.nodeName() == "a" && attr(element, "href").contains("attachment.php?") {
                    break
                }
            }
            sibling = current.nextSibling()
            checked += 1
        }
        return nil
    }

    private static func processAnchorElement(
        _ anchorEl: Element,
        _ inheritedFormat: TextFormat,
        _ builder: BlockListBuilder,
        _ forumBaseUrl: String?
    ) -> TextFormat? {
        let rawHref = attr(anchorEl, "href").discuzTrimmed
        let label = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(anchorEl))

        if anchorEl.childNodeSize() > 0 && anchorEl.childNode(0).nodeName() == "img" {
            if !rawHref.isEmpty && !rawHref.lowercased().hasPrefix("javascript:") {
                let url = DiscuzUrlHelper.normalizeLinkUrl(rawHref, isSmallFont: false, forumBaseUrl: forumBaseUrl)
                builder.addSpan(.link(label: url, url: url, isSmallFont: false))
            }
            return inheritedFormat
        }

        if rawHref.hasPrefix("attachment.php?") {
            builder.addBlock(
                .attachment(
                    url: DiscuzUrlHelper.resolveForumUrl(rawHref, forumBaseUrl),
                    title: label,
                    description: nil
                )
            )
            return nil
        }

        if rawHref.lowercased().hasPrefix("mailto:") {
            let email = rawHref.discuzBefore("mailto:").isEmpty
                ? String(rawHref.dropFirst("mailto:".count)).discuzTrimmed
                : ""
            if !email.isEmpty {
                builder.addSpan(.email(email))
                return nil
            }
        }

        var isSmallFont = inheritedFormat.smallFont
        if anchorEl.childNodeSize() > 0,
           let firstChild = anchorEl.childNode(0) as? Element,
           firstChild.nodeName() == "font",
           attr(firstChild, "size").discuzTrimmed == "1" {
            isSmallFont = true
        }

        if !rawHref.isEmpty {
            let normalizedUrl = DiscuzUrlHelper.normalizeLinkUrl(rawHref, isSmallFont: isSmallFont, forumBaseUrl: forumBaseUrl)
            builder.addSpan(.link(label: label, url: normalizedUrl, isSmallFont: isSmallFont))
        } else if !label.discuzIsBlank {
            var f = inheritedFormat
            f.smallFont = isSmallFont
            builder.addPlainText(label, f)
        }

        // 少数情况下 <a> 内同时包含文本与 <img>
        for img in selectArray(anchorEl, "img") {
            processImageElement(img, builder, forumBaseUrl)
        }
        return nil
    }

    private static func processDivElement(
        _ divEl: Element,
        _ inheritedFormat: TextFormat,
        _ builder: BlockListBuilder
    ) -> TextFormat? {
        if divEl.hasClass("t_attach") || divEl.hasClass("attach_popup") {
            return nil
        }
        if divEl.hasClass("blockcode") {
            let code = parseCodeText(divEl)
            if !code.discuzIsBlank { builder.addBlock(.code(code)) }
            return nil
        }
        if divEl.hasClass("quote") {
            builder.addBlock(parseQuoteElement(divEl))
            return nil
        }
        return inheritedFormat
    }

    private static func parseCodeText(_ container: Element) -> String {
        let code = cloneElement(container)
        for selector in ["script", "style", ".copycode", "[onclick*=copy]", "button"] {
            for el in selectArray(code, selector) {
                try? el.remove()
            }
        }
        let lines = selectArray(code, "ol > li")
        let raw: String
        if !lines.isEmpty {
            raw = lines.map { line -> String in
                if line.childNodeSize() == 1 && line.childNode(0).nodeName() == "br" {
                    return ""
                }
                return wholeText(line)
            }.joined(separator: "\n")
        } else {
            let target = firstMatch(code, "pre") ?? code
            raw = wholeText(target)
        }
        return raw.replacingOccurrences(of: "\u{00a0}", with: " ")
    }

    private static func parseQuoteElement(_ divEl: Element) -> ContentBlock {
        let cloned = cloneElement(divEl)

        var targetTid: String? = nil
        var targetPid: String? = nil
        for anchor in selectArray(cloned, "a") {
            let href = attr(anchor, "href")
            if href.contains("redirect.php?goto=findpost") {
                targetPid = DiscuzUrlHelper.extractQueryParam(href, "pid")
                    ?? nonEmptyRaw(DiscuzUrlHelper.middleString(href, "pid=", "&"))
                targetTid = DiscuzUrlHelper.extractQueryParam(href, "ptid")
                    ?? nonEmptyRaw(DiscuzUrlHelper.middleString(href, "ptid=", "&"))
                break
            }
        }

        var authorAndTime = ""
        if let metaFont = firstMatch(cloned, "font[size=2]") {
            for anchor in selectArray(metaFont, "a") {
                try? anchor.remove()
            }
            let rawMeta = DiscuzTextDecoder.decodeDoubleEscapedEntities(text(metaFont))
            let stripped = quoteMetaTrailingBBCodeRegex?.replaceAll(rawMeta, with: "") ?? rawMeta
            authorAndTime = stripped.discuzTrimmed
            try? metaFont.remove()
        }

        // 移除 display:none 节点
        for el in selectArray(cloned, "[style]") {
            let style = attr(el, "style").lowercased()
            if style.contains("display") && style.contains("none") {
                try? el.remove()
            }
        }

        var rawCleanHtml = ""
        sanitizeQuoteNode(cloned, into: &rawCleanHtml)
        let cleanedHtml = DiscuzTextDecoder.decodeDoubleEscapedEntities(rawCleanHtml)
        let contentText = extractPlainTextFromCleanHtml(cleanedHtml)

        return .quote(
            authorAndTime: authorAndTime,
            contentHtml: cleanedHtml,
            contentText: contentText,
            targetTid: targetTid,
            targetPid: targetPid
        )
    }

    private static let quoteAllowedTags: Set<String> = [
        "a", "br", "p", "b", "i", "strike", "strong", "u", "font"
    ]

    private static func escapeHtmlText(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "&", with: "&amp;")
        s = s.replacingOccurrences(of: "<", with: "&lt;")
        s = s.replacingOccurrences(of: ">", with: "&gt;")
        return s
    }

    private static func escapeHtmlAttr(_ text: String) -> String {
        return escapeHtmlText(text).replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// 等价于 jsoup `Cleaner` + WhiteList(`a[href http/https], br, p, b, i, strike, strong, u, font[color]`)。
    private static func sanitizeQuoteNode(_ node: Node, into out: inout String) {
        if let textNode = node as? TextNode {
            out += escapeHtmlText(textNode.getWholeText())
            return
        }
        guard let el = node as? Element else { return }
        let name = el.nodeName().lowercased()
        if name == "br" {
            out += "<br>"
            return
        }
        if !quoteAllowedTags.contains(name) {
            for child in el.getChildNodes() {
                sanitizeQuoteNode(child, into: &out)
            }
            return
        }
        var attrs = ""
        if name == "a" {
            let href = attr(el, "href").discuzTrimmed
            let lower = href.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                attrs = " href=\"\(escapeHtmlAttr(href))\""
            }
        } else if name == "font" {
            if el.hasAttr("color") {
                attrs = " color=\"\(escapeHtmlAttr(attr(el, "color")))\""
            }
        }
        out += "<\(name)\(attrs)>"
        for child in el.getChildNodes() {
            sanitizeQuoteNode(child, into: &out)
        }
        out += "</\(name)>"
    }

    private static func extractPlainTextFromCleanHtml(_ cleanedHtml: String) -> String {
        guard let body = try? SwiftSoup.parseBodyFragment(cleanedHtml).body() else { return "" }
        var sb = ""
        var stack: [Node] = []
        let bodyChildren = body.getChildNodes()
        if !bodyChildren.isEmpty {
            for idx in stride(from: bodyChildren.count - 1, through: 0, by: -1) {
                stack.append(bodyChildren[idx])
            }
        }
        while let node = stack.popLast() {
            if let textNode = node as? TextNode {
                sb += textNode.text()
                continue
            }
            let name = node.nodeName()
            if name == "br" {
                sb += "\n"
                continue
            }
            if name == "p" {
                if !sb.isEmpty && sb.last != "\n" {
                    sb += "\n"
                }
            }
            let children = node.getChildNodes()
            if !children.isEmpty {
                for idx in stride(from: children.count - 1, through: 0, by: -1) {
                    stack.append(children[idx])
                }
            }
        }
        let cleaned = sb
            .replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .discuzTrimmed
        return DiscuzTextDecoder.decodeDoubleEscapedEntities(cleaned)
    }

    private static func processImageElement(
        _ imgEl: Element,
        _ builder: BlockListBuilder,
        _ forumBaseUrl: String?
    ) {
        let rawSrc = attr(imgEl, "src").discuzTrimmed
        let resolvedSrc = DiscuzUrlHelper.resolveForumUrl(rawSrc, forumBaseUrl)
        let id = attr(imgEl, "id").discuzTrimmed

        if id.hasPrefix("aimg") || rawSrc.contains("images/common/none.gif") {
            var size: Int64 = 0
            if !id.isEmpty, safeCssIdRegex?.matchesFully(id) == true {
                let scope = imgEl.parent()?.parent() ?? imgEl.parent()
                if let scope = scope, let menuEl = firstMatch(scope, "div#\(id)_menu") {
                    let sizeText = DiscuzUrlHelper.middleString(text(menuEl), "(", ")")
                    size = parseSizeText(sizeText)
                }
            }
            builder.addBlock(buildInternalImage(imgEl, size: size, forumBaseUrl: forumBaseUrl))
            return
        }

        if let smileyKey = normalizeSmileyKey(resolvedSrc) {
            builder.addSpan(.emoji(normalizedKey: smileyKey, rawSrc: resolvedSrc))
            return
        }

        let cleanPath = resolvedSrc.discuzBefore("?").discuzBefore("#")
        if cleanPath.lowercased().hasSuffix(smallImageWinPath.lowercased()) {
            builder.addSpan(.smallImage(key: smallImageWinKey, rawSrc: resolvedSrc))
            return
        }

        if isForumUiIcon(rawSrc, resolvedSrc, forumBaseUrl) {
            return
        }

        if rawSrc.lowercased().contains("data:image/") {
            return
        }

        if !resolvedSrc.isEmpty {
            builder.addBlock(.image(fullUrl: resolvedSrc, thumbUrl: nil, fileSizeBytes: 0))
            return
        }

        builder.addBlock(.notice("\(noticeUnparsedImgPrefix)\(resolvedSrc)]]"))
    }

    private static func buildInternalImage(
        _ imgEl: Element,
        size: Int64,
        forumBaseUrl: String?
    ) -> ContentBlock {
        let src = DiscuzUrlHelper.resolveForumUrl(attr(imgEl, "src").discuzTrimmed, forumBaseUrl)
        let file = DiscuzUrlHelper.resolveForumUrl(attr(imgEl, "file").discuzTrimmed, forumBaseUrl)
        let rawOnclick = attr(imgEl, "onclick").discuzTrimmed

        let onclickPath = extractZoomAttachmentUrl(rawOnclick)
        let onclickUrl = onclickPath.isEmpty ? "" : DiscuzUrlHelper.resolveForumUrl(onclickPath, forumBaseUrl)

        let srcPath = src.discuzBefore("?")
        let source: String = srcPath.lowercased().hasSuffix("images/common/none.gif") ? "" : src
        let thumbUrl: String? = source.discuzBefore("?").lowercased().contains("thumb.") ? source : nil
        let fullUrl: String
        if !onclickUrl.isEmpty {
            fullUrl = onclickUrl
        } else if !file.isEmpty {
            fullUrl = file
        } else {
            fullUrl = source
        }

        return .image(fullUrl: fullUrl, thumbUrl: thumbUrl, fileSizeBytes: size)
    }

    private static func extractZoomAttachmentUrl(_ onclick: String) -> String {
        if !onclick.hasPrefix("zoom") || !onclick.contains("attachment") { return "" }
        if let matcher = quotedArgRegex {
            for match in matcher.matches(onclick) {
                guard match.numberOfRanges > 1 else { continue }
                let ns = onclick as NSString
                let candidate = ns.substring(with: match.range(at: 1))
                if candidate.contains("attachment") { return candidate }
            }
        }
        let tail = DiscuzUrlHelper.middleString(onclick, "attachment", "'")
        return tail.isEmpty ? "" : "attachment\(tail)"
    }

    private static func isForumUiIcon(
        _ rawSrc: String, _ resolvedSrc: String, _ forumBaseUrl: String?
    ) -> Bool {
        let checkRaw = rawSrc.lowercased()
        let checkResolved = resolvedSrc.lowercased()
        if checkRaw.hasPrefix("images/") || checkRaw.hasPrefix("/forum/images/") {
            return true
        }
        if checkResolved.contains("4d4y.com/forum/images/") || checkResolved.contains("hi-pda.com/forum/images/") {
            return true
        }
        let base = (forumBaseUrl ?? "").discuzTrimmed.lowercased()
        if !base.isEmpty {
            let normalizedBase = base.hasSuffix("/") ? base : base + "/"
            if checkResolved.hasPrefix(normalizedBase + "images/") {
                return true
            }
        }
        return false
    }

    private static func processVideoScriptNode(_ node: Node, _ builder: BlockListBuilder) {
        let html: String
        if let dataNode = node as? DataNode {
            html = dataNode.getWholeData()
        } else {
            html = (try? node.outerHtml()) ?? ""
        }
        var url = DiscuzUrlHelper.middleString(html, "'src', '", "'")
        if url.hasPrefix("http://player.youku.com/player.php") {
            let sid = DiscuzUrlHelper.middleString(url, "sid/", "/v.swf")
            url = "http://v.youku.com/v_show/id_\(sid)"
            if !url.hasSuffix(".html") { url += ".html" }
            builder.addSpan(
                .link(label: "YouKu视频自动转换手机通道 \(url)", url: url, isSmallFont: false)
            )
        } else if url.hasPrefix("http") {
            builder.addSpan(
                .link(label: "FLASH VIDEO,手机可能不支持 \(url)", url: url, isSmallFont: false)
            )
        }
    }

    // MARK: - Block accumulator (ported BlockListBuilder)

    final class BlockListBuilder {
        private var blocks: [ContentBlock] = []
        private var pendingSpans: [InlineSpan] = []
        private var pendingSpaceFormat: TextFormat? = nil

        func markInlineSpace(_ format: TextFormat = .plain) {
            if pendingSpaceFormat == nil,
               hasMeaningfulSpan(pendingSpans),
               let last = pendingSpans.last,
               last != .lineBreak {
                pendingSpaceFormat = format
            }
        }

        func addPlainText(_ text: String, _ format: TextFormat) {
            if text.isEmpty { return }
            let atLineStart = pendingSpans.isEmpty || pendingSpans.last == .lineBreak
            let normalizedText = atLineStart ? text.discuzTrimStartSpace() : text
            if normalizedText.isEmpty {
                markInlineSpace(format)
                return
            }
            flushPendingSpaceIfNeeded(incomingStartsWithSpace: normalizedText.first?.isInlineSpaceChar ?? false)
            appendPlainTextRaw(normalizedText, format)
        }

        func addSpan(_ span: InlineSpan) {
            flushPendingSpaceIfNeeded(incomingStartsWithSpace: false)
            pendingSpans.append(span)
        }

        func addLineBreak() {
            pendingSpaceFormat = nil
            trimTrailingAsciiSpaceFromLastPlain()
            pendingSpans.append(.lineBreak)
        }

        func addLineBreakIfPendingContent() {
            pendingSpaceFormat = nil
            trimTrailingAsciiSpaceFromLastPlain()
            if hasMeaningfulSpan(pendingSpans), pendingSpans.last != .lineBreak {
                pendingSpans.append(.lineBreak)
            }
        }

        func addBlock(_ block: ContentBlock) {
            flushPendingText()
            blocks.append(block)
        }

        func build() -> [ContentBlock] {
            flushPendingText()
            return blocks
        }

        private func flushPendingSpaceIfNeeded(incomingStartsWithSpace: Bool) {
            guard let spaceFormat = pendingSpaceFormat else { return }
            pendingSpaceFormat = nil
            if incomingStartsWithSpace || lastSpanEndsWithSpace() {
                return
            }
            appendPlainTextRaw(" ", spaceFormat)
        }

        private func lastSpanEndsWithSpace() -> Bool {
            guard let last = pendingSpans.last, case .plain(let text, _) = last,
                  let ch = text.last else {
                return false
            }
            return ch.isInlineSpaceChar
        }

        private func appendPlainTextRaw(_ text: String, _ format: TextFormat) {
            if let last = pendingSpans.last, case .plain(let oldText, let oldFormat) = last,
               oldFormat == format {
                pendingSpans[pendingSpans.count - 1] = .plain(text: oldText + text, format: format)
            } else {
                pendingSpans.append(.plain(text: text, format: format))
            }
        }

        private func trimTrailingAsciiSpaceFromLastPlain() {
            guard let last = pendingSpans.last, case .plain(let text, let format) = last else {
                return
            }
            let trimmed = text.discuzTrimEndSpace()
            if trimmed.isEmpty {
                pendingSpans.removeLast()
            } else if trimmed.count != text.count {
                pendingSpans[pendingSpans.count - 1] = .plain(text: trimmed, format: format)
            }
        }

        private func flushPendingText() {
            pendingSpaceFormat = nil
            if pendingSpans.isEmpty { return }
            if !hasMeaningfulSpan(pendingSpans) {
                pendingSpans.removeAll()
                return
            }
            var start = 0
            var end = pendingSpans.count
            while start < end && isTrimBoundary(pendingSpans[start]) { start += 1 }
            while end > start && isTrimBoundary(pendingSpans[end - 1]) { end -= 1 }
            if start < end {
                var sliced = Array(pendingSpans[start..<end])
                if case .plain(let text, let format) = sliced[0] {
                    let trimmed = text.discuzTrimStartSpace()
                    if trimmed.count != text.count {
                        sliced[0] = .plain(text: trimmed, format: format)
                    }
                }
                if case .plain(let text, let format) = sliced[sliced.count - 1] {
                    let trimmed = text.discuzTrimEndSpace()
                    if trimmed.count != text.count {
                        sliced[sliced.count - 1] = .plain(text: trimmed, format: format)
                    }
                }
                let nonEmpty = sliced.filter { span in
                    if case .plain(let text, _) = span { return !text.isEmpty }
                    return true
                }
                if !nonEmpty.isEmpty {
                    blocks.append(.text(nonEmpty))
                }
            }
            pendingSpans.removeAll()
        }

        private func hasMeaningfulSpan(_ spans: [InlineSpan]) -> Bool {
            return spans.contains { span in
                switch span {
                case .lineBreak:
                    return false
                case .plain(let text, _):
                    return !text.discuzTrimmed.isEmpty
                case .link, .email, .emoji, .smallImage:
                    return true
                }
            }
        }

        private func isTrimBoundary(_ span: InlineSpan) -> Bool {
            switch span {
            case .lineBreak:
                return true
            case .plain(let text, _):
                return text.discuzTrimmed.isEmpty
            default:
                return false
            }
        }
    }
}

private extension Character {
    var isInlineSpaceChar: Bool {
        return self == " " || self == "\u{00a0}" || self.isWhitespace
    }
}