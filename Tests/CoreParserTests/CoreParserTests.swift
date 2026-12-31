import XCTest
import SwiftSoup
@testable import CoreParser

final class CoreParserTests: XCTestCase {

    private func parseBody(
        _ innerHtml: String,
        forumBaseUrl: String? = "https://www.4d4y.com/forum/"
    ) throws -> [ContentBlock] {
        let doc = try SwiftSoup.parse(
            "<table><tbody><tr><td class=\"t_msgfont\">\(innerHtml)</td></tr></tbody></table>"
        )
        let before = try doc.outerHtml()
        guard let td = try? doc.select("td.t_msgfont").first() else {
            XCTFail("missing td.t_msgfont")
            return []
        }
        let blocks = ThreadDetailParser.parseContentBlocks(postMessageEl: td, forumBaseUrl: forumBaseUrl)
        XCTAssertEqual(before, try doc.outerHtml(), "parseContentBlocks must never mutate Document DOM")
        return blocks
    }

    private func plainSpans(_ block: ContentBlock) -> [(String, TextFormat)] {
        guard case .text(let spans) = block else { return [] }
        return spans.compactMap { span in
            if case .plain(let text, let format) = span { return (text, format) }
            return nil
        }
    }

    // 1
    func testTextFormatting_preservesRawColorAndDecodesEmojiWithoutEntityLeak() throws {
        let blocks = try parseBody(
            """
            普通 &lt;tag&gt; &amp;#128512;
            <strong>粗体</strong>
            <i>斜体</i>
            <u>下划线</u>
            <strike>删除线</strike>
            <font color="#ffffff">纯白原样透传</font>
            <font color="black">纯黑原样透传</font>
            <font color="#ff0000"><font size="4">继承红色</font><font color="blue">覆盖蓝色</font>恢复红色</font>
            <font size="1">小字号</font>
            """
        )

        XCTAssertEqual(blocks.count, 1)
        let spans = plainSpans(blocks[0])
        XCTAssertTrue(spans.contains { $0.0.contains("普通 <tag> \u{1F600}") && $0.1.isPlain })
        XCTAssertTrue(spans.contains { $0.0 == "粗体" && $0.1.bold })
        XCTAssertTrue(spans.contains { $0.0 == "斜体" && $0.1.italic })
        XCTAssertTrue(spans.contains { $0.0 == "下划线" && $0.1.underline })
        XCTAssertTrue(spans.contains { $0.0 == "删除线" && $0.1.strikethrough })
        XCTAssertTrue(spans.contains { $0.0 == "纯白原样透传" && $0.1.rawColor == "#ffffff" })
        XCTAssertTrue(spans.contains { $0.0 == "纯黑原样透传" && $0.1.rawColor == "black" })
        XCTAssertTrue(spans.contains { $0.0 == "继承红色" && $0.1.rawColor == "#ff0000" })
        XCTAssertTrue(spans.contains { $0.0 == "覆盖蓝色" && $0.1.rawColor == "blue" })
        XCTAssertTrue(spans.contains { $0.0 == "恢复红色" && $0.1.rawColor == "#ff0000" })
        XCTAssertTrue(spans.contains { $0.0 == "小字号" && $0.1.smallFont })
    }

    // 2
    func testLinksAndEmails_supportAnchorsPlainTextDetectionAndSmallFontOldDomainReplacement() throws {
        let blocks = try parseBody(
            """
            访问 https://example.com/a?b=1 或 www.test.org/path 联系 user@example.com
            <br>
            <a href="https://www.hi-pda.com/forum/viewthread.php?tid=1579403"><font size="1">来自小尾巴</font></a>
            <font size="1"><a href="https://www.hi-pda.com/forum/space.php?uid=1">外层小字号</a></font>
            <a href="https://www.hi-pda.com/forum/viewthread.php?tid=999">普通链接不替换</a>
            <a href="mailto:hi@4d4y.com">发邮件</a>
            """
        )
        XCTAssertEqual(blocks.count, 1)
        guard case .text(let spans) = blocks[0] else { return XCTFail("expected text") }
        let links = spans.compactMap { span -> (String, String, Bool)? in
            if case .link(let label, let url, let small) = span { return (label, url, small) }
            return nil
        }
        let emails = spans.compactMap { span -> String? in
            if case .email(let email) = span { return email }
            return nil
        }
        XCTAssertTrue(links.contains { $0.1 == "https://example.com/a?b=1" && !$0.2 })
        XCTAssertTrue(links.contains { $0.1 == "https://www.test.org/path" && !$0.2 })
        XCTAssertTrue(links.contains {
            $0.0 == "来自小尾巴" && $0.1 == "https://www.4d4y.com/forum/viewthread.php?tid=1579403" && $0.2
        })
        XCTAssertTrue(links.contains {
            $0.0 == "外层小字号" && $0.1 == "https://www.4d4y.com/forum/space.php?uid=1" && $0.2
        })
        XCTAssertTrue(links.contains {
            $0.0 == "普通链接不替换" && $0.1 == "https://www.hi-pda.com/forum/viewthread.php?tid=999" && !$0.2
        })
        XCTAssertEqual(emails, ["user@example.com", "hi@4d4y.com"])
        XCTAssertTrue(spans.contains(.lineBreak))
    }

    // 3
    func testSmiliesAndSmallImages_normalizeKeysAndSkipForumUiIcons() throws {
        XCTAssertEqual(
            ThreadDetailParser.normalizeSmileyKey("https://img02.4d4y.com/forum/images/smilies/default/smile.gif"),
            "default_smile"
        )
        XCTAssertEqual(
            ThreadDetailParser.normalizeSmileyKey("images/smilies/coolmonkey/01.gif?v=1"),
            "coolmonkey_01"
        )
        XCTAssertEqual(
            ThreadDetailParser.normalizeSmileyKey("https://www.4d4y.com/forum/images/smilies/grapeman/24.png"),
            "grapeman_24"
        )
        XCTAssertNil(ThreadDetailParser.normalizeSmileyKey("https://img02.4d4y.com/forum/images/default/attachimg.gif"))
        XCTAssertNil(ThreadDetailParser.normalizeSmileyKey(""))

        let blocks = try parseBody(
            """
            你好
            <img src="https://img02.4d4y.com/forum/images/smilies/default/smile.gif" />
            <img src="images/smilies/coolmonkey/01.gif" />
            <img src="https://img02.4d4y.com/forum/images/smilies/grapeman/08.gif" />
            <img src="https://img02.4d4y.com/forum/attachments/day_140621/1406211752793e731a4fec8f7b.png" />
            <img src="https://img02.4d4y.com/forum/images/default/attachimg.gif" />
            <img src="data:image/png;base64,iVBORw0KGgo=" />
            """
        )
        XCTAssertEqual(blocks.count, 1)
        guard case .text(let spans) = blocks[0] else { return XCTFail("expected text") }
        let emojis = spans.compactMap { span -> String? in
            if case .emoji(let key, _) = span { return key }
            return nil
        }
        XCTAssertEqual(emojis, ["default_smile", "coolmonkey_01", "grapeman_08"])
        let smallImages = spans.compactMap { span -> String? in
            if case .smallImage(let key, _) = span { return key }
            return nil
        }
        XCTAssertEqual(smallImages, [ThreadDetailParser.smallImageWinKey])
    }

    // 4
    func testQuoteBlock_removesMetaAndDisplayNoneWithoutMutatingDom() throws {
        let html = """
            <div class="quote">
              <blockquote>
                <font size="2"><font color="#999999">Alice 发表于 2026-11-20 09:00</font>
                  <a href="https://www.4d4y.com/forum/redirect.php?goto=findpost&amp;pid=55001&amp;ptid=22001">跳转</a>[/img][/url]
                </font>
                <br>可见引用&amp;#128076;
                <span style="display: none">隐藏水印内容</span>
                <div style="color:red; display:none;">另一隐藏段</div>
              </blockquote>
            </div>
            <br>跟帖回复
            """
        let doc = try SwiftSoup.parse("<table><tbody><tr><td class=\"t_msgfont\">\(html)</td></tr></tbody></table>")
        let before = try doc.outerHtml()
        let td = try doc.select("td.t_msgfont").first()!
        let blocks = ThreadDetailParser.parseContentBlocks(postMessageEl: td)
        XCTAssertEqual(before, try doc.outerHtml())
        XCTAssertEqual(try doc.select("div.quote font[size=2]").size(), 1)
        XCTAssertEqual(try doc.select("div.quote [style*=display][style*=none]").size(), 2)

        XCTAssertEqual(blocks.count, 2)
        guard case .quote(let authorAndTime, let contentHtml, let contentText, let targetTid, let targetPid) = blocks[0] else {
            return XCTFail("expected quote")
        }
        XCTAssertEqual(targetTid, "22001")
        XCTAssertEqual(targetPid, "55001")
        XCTAssertEqual(authorAndTime, "Alice 发表于 2026-11-20 09:00")
        XCTAssertEqual(ContentBlock.quoteAuthor(from: authorAndTime), "Alice")
        XCTAssertEqual(ContentBlock.quoteTime(from: authorAndTime), "2026-11-20 09:00")
        XCTAssertEqual(contentText, "可见引用\u{1F44C}")
        XCTAssertFalse(contentHtml.contains("隐藏水印内容"))
        XCTAssertFalse(contentHtml.contains("另一隐藏段"))
        XCTAssertFalse(contentText.contains("隐藏水印内容"))

        XCTAssertEqual(blocks[1], .text([.plain(text: "跟帖回复", format: .plain)]))
    }

    // 5
    func testGoToFloorBlock_parsesReplyStrongAndKeepsRegularStrongAsBold() throws {
        let blocks = try parseBody(
            """
            <strong>回复 <a href="redirect.php?goto=findpost&amp;pid=66001&amp;ptid=33001">12#</a> <i>Bob</i></strong>
            <br>
            <strong>普通加粗文本</strong>
            """
        )
        XCTAssertEqual(blocks.count, 2)
        guard case .goToFloor(let label, let targetTid, let targetPid, let floor, let author) = blocks[0] else {
            return XCTFail("expected goto floor")
        }
        XCTAssertEqual(label, "回复 12# Bob")
        XCTAssertEqual(targetTid, "33001")
        XCTAssertEqual(targetPid, "66001")
        XCTAssertEqual(floor, 12)
        XCTAssertEqual(author, "Bob")

        XCTAssertEqual(blocks[1], .text([.plain(text: "普通加粗文本", format: TextFormat(bold: true))]))
    }

    // 6
    func testImages_respectOnclickOverFileOverThumbPriorityAndAttachImgSize() throws {
        let postHtml = """
            <html><body><div id="wrap"><div id="postlist"><div id="post_90001"><table><tbody><tr>
              <td class="postauthor"><div class="postinfo"><a href="space.php?uid=9001">ImgAuthor</a></div></td>
              <td class="postcontent">
                <div class="postinfo"><strong><a><em>1</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 12:00</em></div></div></div>
                <div class="defaultpost"><div class="postmessage">
                  <div class="t_msgfontfix">
                    <table><tbody><tr><td class="t_msgfont">
                      <img id="aimg_101" src="attachments/day_260101/pic1.jpg.thumb.jpg" file="attachments/day_260101/pic1_mid.jpg" onclick="zoom(this, 'attachments/day_260101/pic1_full.jpg')" />
                      <div class="t_attach" id="aimg_101_menu">下载 (1.5 MB)</div>
                      <img id="aimg_102" src="images/common/none.gif" file="https://img02.4d4y.com/forum/attachments/day_260101/pic2.png" />
                      <div class="t_attach" id="aimg_102_menu">下载 (512 Bytes)</div>
                      <img id="aimg_103" src="https://img02.4d4y.com/forum/attachments/day_260101/pic3.thumb.jpg" />
                      <img src="https://cdn.example.invalid/external.webp" />
                      <img src="" />
                    </td></tr></tbody></table>
                    <div class="postattachlist">
                      <dl class="t_attachlist attachimg">
                        <dt><em>(2.5 KB)</em></dt>
                        <dd><img src="attachments/day_260101/tail.thumb.jpg" file="attachments/day_260101/tail.jpg" /></dd>
                      </dl>
                    </div>
                  </div>
                </div></div>
              </td>
            </tr></tbody></table></div></div></div></body></html>
            """
        let page = ThreadDetailParser.parse(html: postHtml, forumBaseUrl: "https://www.4d4y.com/forum/")
        let blocks = page.floors.first?.blocks ?? []
        let images = blocks.compactMap { block -> (String, String?, Int64)? in
            if case .image(let full, let thumb, let size) = block { return (full, thumb, size) }
            return nil
        }
        let notices = blocks.compactMap { block -> String? in
            if case .notice(let msg) = block { return msg }
            return nil
        }
        XCTAssertEqual(images.count, 5)
        // 1: onclick 优先
        XCTAssertEqual(images[0].0, "https://www.4d4y.com/forum/attachments/day_260101/pic1_full.jpg")
        XCTAssertEqual(images[0].1, "https://www.4d4y.com/forum/attachments/day_260101/pic1.jpg.thumb.jpg")
        XCTAssertEqual(images[0].2, 1572864)
        // 2: file 优先于 none.gif
        XCTAssertEqual(images[1].0, "https://img02.4d4y.com/forum/attachments/day_260101/pic2.png")
        XCTAssertNil(images[1].1)
        XCTAssertEqual(images[1].2, 512)
        // 3: 仅 thumb.
        XCTAssertEqual(images[2].0, "https://img02.4d4y.com/forum/attachments/day_260101/pic3.thumb.jpg")
        XCTAssertEqual(images[2].1, "https://img02.4d4y.com/forum/attachments/day_260101/pic3.thumb.jpg")
        XCTAssertEqual(images[2].2, 0)
        // 4: 外链
        XCTAssertEqual(images[3].0, "https://cdn.example.invalid/external.webp")
        XCTAssertNil(images[3].1)
        XCTAssertEqual(images[3].2, 0)
        // 5: 文末 dl.attachimg
        XCTAssertEqual(images[4].0, "https://www.4d4y.com/forum/attachments/day_260101/tail.jpg")
        XCTAssertEqual(images[4].1, "https://www.4d4y.com/forum/attachments/day_260101/tail.thumb.jpg")
        XCTAssertEqual(images[4].2, 2560)

        XCTAssertEqual(notices, ["[[ERROR:UNPARSED IMG:]]"])
        XCTAssertEqual(ThreadDetailParser.parseSizeText("invalid"), -1)
        XCTAssertEqual(ThreadDetailParser.parseSizeText("NaN KB"), -1)
    }

    // 7
    func testAttachments_coverInlineSpanDirectAnchorAndTailAttachListWithoutDomMutation() throws {
        let html = """
            <html><body><div id="wrap"><div id="postlist"><div id="post_90002"><table><tbody><tr>
              <td class="postauthor"><div class="postinfo"><a href="space.php?uid=9002">AttAuthor</a></div></td>
              <td class="postcontent">
                <div class="postinfo"><strong><a><em>1</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 13:00</em></div></div></div>
                <div class="defaultpost"><div class="postmessage">
                  <div class="t_msgfontfix">
                    <table><tbody><tr><td class="t_msgfont">
                      <span><a href="attachment.php?aid=111">manual.pdf</a></span> (120 KB, 下载次数: 5)
                      <span>
                        <img id="aimg_222" src="images/common/none.gif" file="https://img02.4d4y.com/forum/attachments/day_260101/in_span.png" />
                        <div class="t_attach" id="aimg_222_menu"><a href="attachment.php?aid=222&amp;nothumb=yes">下载</a> (4 KB)</div>
                      </span>
                      <a href="attachment.php?aid=333">direct.zip</a>
                    </td></tr></tbody></table>
                  </div>
                  <dl class="t_attachlist">
                    <dd><p class="attachname"><a href="attachment.php?aid=444">archive.tar.gz</a> (2.1 MB) 下载次数: 3</p></dd>
                  </dl>
                </div></div>
              </td>
            </tr></tbody></table></div></div></div></body></html>
            """
        let doc = try SwiftSoup.parse(html)
        let before = try doc.outerHtml()
        let page = ThreadDetailParser.parse(doc: doc, forumBaseUrl: "https://www.4d4y.com/forum/")
        XCTAssertEqual(before, try doc.outerHtml())
        let blocks = page.floors.first?.blocks ?? []
        let attachments = blocks.compactMap { block -> (String, String, String?)? in
            if case .attachment(let url, let title, let desc) = block { return (url, title, desc) }
            return nil
        }
        XCTAssertEqual(attachments.count, 3)
        XCTAssertEqual(attachments[0].0, "https://www.4d4y.com/forum/attachment.php?aid=111")
        XCTAssertEqual(attachments[0].1, "manual.pdf")
        XCTAssertEqual(attachments[0].2, "(120 KB, 下载次数: 5)")
        let leakedDesc = blocks.contains { block in
            plainSpans(block).contains { $0.0.contains("下载次数: 5") }
        }
        XCTAssertFalse(leakedDesc)

        XCTAssertEqual(attachments[1].0, "https://www.4d4y.com/forum/attachment.php?aid=333")
        XCTAssertEqual(attachments[1].1, "direct.zip")
        XCTAssertNil(attachments[1].2)

        XCTAssertEqual(attachments[2].0, "https://www.4d4y.com/forum/attachment.php?aid=444")
        XCTAssertEqual(attachments[2].1, "archive.tar.gz")
        XCTAssertEqual(attachments[2].2, "(2.1 MB) 下载次数: 3")

        let images = blocks.compactMap { block -> (String, Int64)? in
            if case .image(let full, _, let size) = block { return (full, size) }
            return nil
        }
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images[0].0, "https://img02.4d4y.com/forum/attachments/day_260101/in_span.png")
        XCTAssertEqual(images[0].1, 4096)
    }

    // 8
    func testListsTablesAndVideoScripts_produceExpectedSeparatorsAndLinks() throws {
        let blocks = try parseBody(
            """
            <ul><li>第一项</li><li>第二项</li></ul>
            <table><tbody><tr><td>格1</td><td>格2</td></tr><tr><td>格3</td></tr></tbody></table>
            <script>'src', 'http://player.youku.com/player.php/sid/XNzIyMTUxMzEy.html/v.swf'</script>
            <p class="imgtitle">应忽略的图片标题</p>
            <div class="attach_popup">应忽略的弹窗</div>
            """
        )
        XCTAssertEqual(blocks.count, 1)
        guard case .text(let spans) = blocks[0] else { return XCTFail("expected text") }
        let joined = spans.compactMap { span -> String? in
            if case .plain(let text, _) = span { return text }
            return nil
        }.joined(separator: "|")
        XCTAssertTrue(joined.contains("第一项"))
        XCTAssertTrue(joined.contains("第二项"))
        XCTAssertTrue(joined.contains("格1"))
        XCTAssertTrue(joined.contains("格2"))
        XCTAssertFalse(joined.contains("应忽略的图片标题"))
        XCTAssertFalse(joined.contains("应忽略的弹窗"))
        XCTAssertGreaterThanOrEqual(spans.filter { $0 == .lineBreak }.count, 2)
        let youkuLinks = spans.compactMap { span -> String? in
            if case .link(_, let url, _) = span { return url }
            return nil
        }
        XCTAssertEqual(youkuLinks, ["http://v.youku.com/v_show/id_XNzIyMTUxMzEy.html"])
    }

    // 9
    func testRelativeLinks_preserveRelativePathsWhenForumBaseUrlIsNullAndResolveWhenProvided() throws {
        let html = """
            <a href="/">首页</a>
            <a href="/forum/viewthread.php?tid=1">根路径帖子</a>
            <a href="search.php?srchtxt=hi">搜索</a>
            <a href="pm.php?filter=privatepm">短消息</a>
            <a href="my.php?item=favorites">收藏</a>
            <a href="viewthread.php?tid=2">相对帖子</a>
            <a href="www.test.org/path">裸外链</a>
            <a href="example.com/search.php">外站脚本</a>
            """
        func links(_ blocks: [ContentBlock]) -> [String: String] {
            var out: [String: String] = [:]
            for block in blocks {
                if case .text(let spans) = block {
                    for span in spans {
                        if case .link(let label, let url, _) = span { out[label] = url }
                    }
                }
            }
            return out
        }
        let relative = links(try parseBody(html, forumBaseUrl: nil))
        XCTAssertEqual(relative["首页"], "/")
        XCTAssertEqual(relative["根路径帖子"], "/forum/viewthread.php?tid=1")
        XCTAssertEqual(relative["搜索"], "search.php?srchtxt=hi")
        XCTAssertEqual(relative["短消息"], "pm.php?filter=privatepm")
        XCTAssertEqual(relative["收藏"], "my.php?item=favorites")
        XCTAssertEqual(relative["相对帖子"], "viewthread.php?tid=2")
        XCTAssertEqual(relative["裸外链"], "https://www.test.org/path")
        XCTAssertEqual(relative["外站脚本"], "https://example.com/search.php")

        let resolved = links(try parseBody(html, forumBaseUrl: "https://www.4d4y.com/forum/"))
        XCTAssertEqual(resolved["首页"], "https://www.4d4y.com/")
        XCTAssertEqual(resolved["根路径帖子"], "https://www.4d4y.com/forum/viewthread.php?tid=1")
        XCTAssertEqual(resolved["搜索"], "https://www.4d4y.com/forum/search.php?srchtxt=hi")
        XCTAssertEqual(resolved["短消息"], "https://www.4d4y.com/forum/pm.php?filter=privatepm")
        XCTAssertEqual(resolved["收藏"], "https://www.4d4y.com/forum/my.php?item=favorites")
        XCTAssertEqual(resolved["相对帖子"], "https://www.4d4y.com/forum/viewthread.php?tid=2")
        XCTAssertEqual(resolved["裸外链"], "https://www.test.org/path")
        XCTAssertEqual(resolved["外站脚本"], "https://example.com/search.php")
    }

    // 10
    func testInlineWhitespace_preservesSingleSpaceBetweenInlineElementsWithoutBlockEdgeSpaces() throws {
        let combo1 = try parseBody(#"   文字 <a href="https://a.com">链接</a> <b>粗</b>   "#)
        XCTAssertEqual(combo1, [
            .text([
                .plain(text: "文字 ", format: .plain),
                .link(label: "链接", url: "https://a.com", isSmallFont: false),
                .plain(text: " ", format: .plain),
                .plain(text: "粗", format: TextFormat(bold: true))
            ])
        ])

        let combo2 = try parseBody(#"  <a href="https://a.com">A</a>   <a href="https://b.com">B</a>  "#)
        XCTAssertEqual(combo2, [
            .text([
                .link(label: "A", url: "https://a.com", isSmallFont: false),
                .plain(text: " ", format: .plain),
                .link(label: "B", url: "https://b.com", isSmallFont: false)
            ])
        ])

        let combo3 = try parseBody("  <b>A</b>   \n\t   <i>B</i>  ")
        XCTAssertEqual(combo3, [
            .text([
                .plain(text: "A", format: TextFormat(bold: true)),
                .plain(text: " ", format: .plain),
                .plain(text: "B", format: TextFormat(italic: true))
            ])
        ])

        let combo4 = try parseBody(
            """
              https://a.com https://b.com
              <br>
              第二行
              <img src="https://cdn.example.invalid/pic.jpg" />
              图后文本
            """
        )
        XCTAssertEqual(combo4.count, 3)
        XCTAssertEqual(combo4[0], .text([
            .link(label: "https://a.com", url: "https://a.com", isSmallFont: false),
            .plain(text: " ", format: .plain),
            .link(label: "https://b.com", url: "https://b.com", isSmallFont: false),
            .lineBreak,
            .plain(text: "第二行", format: .plain)
        ]))
        XCTAssertEqual(combo4[1], .image(fullUrl: "https://cdn.example.invalid/pic.jpg", thumbUrl: nil, fileSizeBytes: 0))
        XCTAssertEqual(combo4[2], .text([.plain(text: "图后文本", format: .plain)]))
    }

    // 11
    func testInterleavedBlocks_preserveTextImageTextOrderAndTableCellSpacing() throws {
        let interleaved = try parseBody(
            #"图前正文<img src="https://cdn.example.invalid/mid.jpg" />图后正文<div class="quote"><blockquote><font size="2">Bob 发表于 10:00</font>引用正文</blockquote></div>引后正文"#
        )
        XCTAssertEqual(interleaved.count, 5)
        XCTAssertEqual(interleaved[0], .text([.plain(text: "图前正文", format: .plain)]))
        XCTAssertEqual(interleaved[1], .image(fullUrl: "https://cdn.example.invalid/mid.jpg", thumbUrl: nil, fileSizeBytes: 0))
        XCTAssertEqual(interleaved[2], .text([.plain(text: "图后正文", format: .plain)]))
        guard case .quote(let authorAndTime, _, let contentText, _, _) = interleaved[3] else {
            return XCTFail("expected quote")
        }
        XCTAssertEqual(authorAndTime, "Bob 发表于 10:00")
        XCTAssertEqual(contentText, "引用正文")
        XCTAssertEqual(interleaved[4], .text([.plain(text: "引后正文", format: .plain)]))

        let tableBlocks = try parseBody(
            "<table><tbody><tr><td>格1</td><td>格2</td></tr><tr><td>格3</td></tr></tbody></table>"
        )
        XCTAssertEqual(tableBlocks, [
            .text([
                .plain(text: "格1 格2", format: .plain),
                .lineBreak,
                .plain(text: "格3", format: .plain)
            ])
        ])
    }
}