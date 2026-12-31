import XCTest
import SwiftSoup
@testable import CoreParser

final class ThreadDetailParserTests: XCTestCase {

    func testBlockcodeList_preservesIndentationEmptyLinesAndDomWithoutCopyControls() throws {
        let body = try SwiftSoup.parseBodyFragment(
            """
            前文<div class="blockcode"><div><ol>
              <li>if (x &lt; 3) {</li>
              <li>&nbsp;&nbsp;<span>println(&quot;复制代码&quot;)</span></li>
              <li><br></li>
              <li>}</li>
            </ol></div><em onclick="copycode(this)">复制代码</em></div>后文
            """
        ).body()!
        let before = try body.outerHtml()
        XCTAssertEqual(
            ThreadDetailParser.parseContentBlocks(postMessageEl: body),
            [
                .text([.plain(text: "前文", format: .plain)]),
                .code("if (x < 3) {\n  println(\"复制代码\")\n\n}"),
                .text([.plain(text: "后文", format: .plain)])
            ]
        )
        XCTAssertEqual(before, try body.outerHtml())
    }

    func testBlockcodePre_preservesTabsLineBreaksLiteralEntitiesAndTrailingSpaces() throws {
        let body = try SwiftSoup.parseBodyFragment(
            "<div class='blockcode'><pre>\t&lt;b&gt;\n  &amp;lt;<br>  end  <button>复制代码</button></pre></div>"
        ).body()!
        XCTAssertEqual(
            ThreadDetailParser.parseContentBlocks(postMessageEl: body),
            [.code("\t<b>\n  &lt;\n  end  ")]
        )
    }

    func testTitle_fallsBackToThreadTitleWithoutMutatingDomAndDecodesEmoji() throws {
        let html = """
            <html><body><div id="wrap">
              <div id="nav"><a href="index.php">4D4Y</a> » <a href="forumdisplay.php?fid=6&amp;page=1">Buy &amp; Sell</a> »</div>
              <div id="threadtitle">
                <h1><a href="forumdisplay.php?fid=6&amp;typeid=1">[手机]</a> 出二手设备&amp;#128512;</h1>
              </div>
              <div id="postlist">
                <div id="post_88001"><table><tbody><tr>
                  <td class="postauthor"><div class="postinfo"><a href="space.php?uid=50001">Seller</a></div></td>
                  <td class="postcontent">
                    <div class="postinfo"><strong><a href="javascript:;"><em>1</em><sup>#</sup></a></strong>
                      <div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 10:00</em></div></div>
                    </div>
                    <span class="postratings"><a href="misc.php?action=viewwarning&amp;tid=12345&amp;uid=50001">警告</a></span>
                    <div class="defaultpost"><div class="postmessage">
                      <div class="t_msgfontfix"><table><tbody><tr><td class="t_msgfont">正文内容</td></tr></tbody></table></div>
                    </div></div>
                  </td>
                </tr></tbody></table></div>
              </div>
            </div></body></html>
            """
        let doc = try SwiftSoup.parse(html)
        let before = try doc.outerHtml()
        let page = ThreadDetailParser.parse(
            doc: doc, tid: "12345", avatarBaseUrl: "https://img.example.invalid/avatar/"
        )
        XCTAssertEqual(before, try doc.outerHtml())
        XCTAssertEqual(page.fid, 6)
        XCTAssertEqual(page.title, "出二手设备\u{1F600}")
        XCTAssertEqual(page.floors.count, 1)
        let floor = page.floors[0]
        XCTAssertTrue(floor.isWarned)
        XCTAssertEqual(floor.timePost, "2026-11-25 10:00")
        XCTAssertEqual(floor.avatarUrl, "https://img.example.invalid/avatar/000/05/00/01_avatar_middle.jpg")
        XCTAssertEqual(floor.blocks, [.text([.plain(text: "正文内容", format: .plain)])])
    }

    func testMissingPostListAndEdgeFloorsAndDeepDomDoNotCrashOrMutate() throws {
        let noListPage = ThreadDetailParser.parse(
            html: #"<html><body><div id="wrap"><div class="alert_error">指定的主题不存在或已被删除</div></div></body></html>"#,
            tid: "bad_tid"
        )
        XCTAssertFalse(noListPage.hasPostList)
        XCTAssertNil(noListPage.tid) // 非数字 tid 不被接受，与 NG 行为一致
        XCTAssertTrue(noListPage.floors.isEmpty)

        let edgeHtml = """
            <html><body><div id="wrap"><div id="postlist">
              <div id="postlistreply">ignored</div>
              <div id="post_1001"><table><tbody><tr>
                <td class="postauthor"><div class="postinfo"><a href="space.php?uid=101">A</a></div></td>
                <td class="postcontent">
                  <div class="postinfo"><strong><a><em>1</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 01:00</em></div></div></div>
                  <div class="defaultpost"><div class="postmessage"><div class="locked">提示: 作者被禁止</div></div></div>
                </td>
              </tr></tbody></table></div>
              <div id="post_1002"><table><tbody><tr>
                <td class="postauthor"><div class="postinfo"><a href="space.php?uid=102">B</a></div></td>
                <td class="postcontent">
                  <div class="postinfo"><strong><a><em>2</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 02:00</em></div></div></div>
                  <div class="defaultpost"><div class="postmessage"></div></div>
                </td>
              </tr></tbody></table></div>
              <div id="post_1003"><table><tbody><tr>
                <td class="postauthor"><div class="postinfo"><a href="space.php?uid=103">C</a></div></td>
                <td class="postcontent">
                  <div class="postinfo"><strong><a><em>3</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-11-25 03:00</em></div></div></div>
                  <div class="defaultpost"><div class="postmessage"><div class="t_msgfontfix"><table><tbody><tr><td class="t_msgfont"></td></tr></tbody></table></div></div></div>
                </td>
              </tr></tbody></table></div>
            </div></div></body></html>
            """
        let edgePage = ThreadDetailParser.parse(html: edgeHtml)
        XCTAssertTrue(edgePage.hasPostList)
        XCTAssertEqual(edgePage.floors.count, 3)
        XCTAssertEqual(edgePage.floors[0].blocks, [.notice("提示: 作者被禁止")])
        XCTAssertEqual(edgePage.floors[1].blocks, [.notice(ThreadDetailParser.noticeContentNotFound)])
        XCTAssertEqual(edgePage.floors[2].blocks, [.notice(ThreadDetailParser.noticeEmptyContent)])

        // 深层嵌套 DOM（非递归遍历）
        let deepInner = String(repeating: "<div>", count: 300) + "深层文本" + String(repeating: "</div>", count: 300)
        let deepDoc = try SwiftSoup.parse("<table><tbody><tr><td class=\"t_msgfont\">\(deepInner)</td></tr></tbody></table>")
        let td = try deepDoc.select("td.t_msgfont").first()!
        let blocks = ThreadDetailParser.parseContentBlocks(postMessageEl: td)
        XCTAssertEqual(blocks, [.text([.plain(text: "深层文本", format: .plain)])])
    }

    func testTidFallback_extractsFromLinksWhenOmitted() throws {
        let html = """
            <html><body><div id="wrap">
              <div class="forumcontrol"><div class="pages"><strong>1</strong><a href="viewthread.php?tid=778899&amp;page=2">2</a></div></div>
              <div id="postlist"></div>
            </div></body></html>
            """
        let page = ThreadDetailParser.parse(html: html)
        XCTAssertEqual(page.tid, "778899")
        XCTAssertEqual(page.page, 1)
        XCTAssertEqual(page.lastPage, 2)
    }

    func testPagination_whenTidProvidedAndPagesPresent() throws {
        let html = """
            <html><body><div id="wrap">
              <div class="forumcontrol"><div class="pages"><strong>1</strong><a href="viewthread.php?tid=555&amp;page=2">2</a><a href="viewthread.php?tid=555&amp;page=3">3</a></div></div>
              <div id="postlist"></div>
            </div></body></html>
            """
        let page = ThreadDetailParser.parse(html: html, tid: "555")
        XCTAssertEqual(page.tid, "555")
        XCTAssertEqual(page.lastPage, 3)
    }

    func testInlineAttachMarkerMovesImageToMarkerAndParsesPostStatus() throws {
        let html = """
            <html><body><div id="wrap"><div id="postlist">
              <div id="post_2001"><table><tbody><tr>
                <td class="postauthor"><div class="postinfo"><a href="space.php?uid=101">A</a></div></td>
                <td class="postcontent">
                  <div class="postinfo"><strong><a><em>1</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-12-31 10:00</em></div></div></div>
                  <div class="defaultpost"><div class="postmessage">
                    <div class="t_msgfontfix"><table><tbody><tr><td class="t_msgfont"><i class="pstatus"> 本帖最后由 A 于 2026-12-31 12:00 编辑 </i><br>前文<br>[attach]6193834[/attach]<br>后文</td></tr></tbody></table></div>
                    <div class="postattachlist">
                      <dl class="attachimg">
                        <dt><img src="https://www.4d4y.com/forum/images/common/none.gif" file="https://img.example.invalid/attachments/a.png" id="aimg_6193834"></dt>
                        <dd><p>a.png (5.21 MB)</p></dd>
                      </dl>
                    </div>
                    <dl class="t_attachlist">
                      <dt></dt>
                      <dd><p class="attachname"><a href="attachment.php?aid=abc">file.ipa</a> (5.21 MB)</p><span class="attachmeta">下载次数: 7</span></dd>
                    </dl>
                  </div></div>
                </td>
              </tr></tbody></table></div>
            </div></div></body></html>
            """
        let page = ThreadDetailParser.parse(html: html, tid: "2001")
        XCTAssertEqual(page.floors.count, 1)
        let floor = page.floors[0]
        XCTAssertEqual(floor.postStatus, "本帖最后由 A 于 2026-12-31 12:00 编辑")
        let blocks = floor.blocks
        XCTAssertFalse(blocks.contains { block in
            if case .text(let spans) = block {
                return spans.contains { span in
                    if case .plain(let text, _) = span { return text.contains("[attach]") }
                    return false
                }
            }
            return false
        })
        // 图片应插在「前文」和「后文」之间，而不是追加在正文末尾
        let imageIndex = try XCTUnwrap(blocks.firstIndex { block in
            if case .image(let full, _, _) = block { return full == "https://img.example.invalid/attachments/a.png" }
            return false
        })
        XCTAssertTrue(blocks[..<imageIndex].contains { block in
            if case .text(let spans) = block {
                return spans.contains { if case .plain(let text, _) = $0 { return text.contains("前文") }; return false }
            }
            return false
        })
        XCTAssertTrue(blocks[(imageIndex + 1)...].contains { block in
            if case .text(let spans) = block {
                return spans.contains { if case .plain(let text, _) = $0 { return text.contains("后文") }; return false }
            }
            return false
        })
        // 下载次数即使位于 p.attachname 外，也应拼进附件描述
        let attachment = blocks.compactMap { block -> (String, String?)? in
            if case .attachment(_, let title, let description) = block { return (title, description) }
            return nil
        }.first
        XCTAssertEqual(attachment?.0, "file.ipa")
        XCTAssertTrue(attachment?.1?.contains("下载次数: 7") == true)
    }
}

extension ThreadDetailParserTests {
    func testInlineAttachmentReadsDownloadCountFromHiddenPopup() throws {
        let body = try SwiftSoup.parseBodyFragment(
            """
            <div class="t_msgfont">
              <img src="images/attachicons/common.gif" border="0" alt="" />
              <span style="white-space: nowrap" id="attach_6193903"><a href="attachment.php?aid=abc123" target="_blank"><strong>FourD4Y-unsigned.ipa</strong></a></span> (5.21 MB)
              <div class="t_attach" id="attach_6193903_menu" style="position: absolute; display: none">
                <br />下载次数: 12<br />
                <div class="t_smallfont">2026-12-31 20:51</div>
              </div>
              后续正文
            </div>
            """
        ).body()!
        let blocks = ThreadDetailParser.parseContentBlocks(postMessageEl: body)
        let attachment = try XCTUnwrap(blocks.compactMap { block -> (String, String?)? in
            if case .attachment(_, let title, let description) = block { return (title, description) }
            return nil
        }.first)
        XCTAssertEqual(attachment.0, "FourD4Y-unsigned.ipa")
        XCTAssertTrue(attachment.1?.contains("(5.21 MB)") == true)
        XCTAssertTrue(attachment.1?.contains("下载次数: 12") == true)
        XCTAssertFalse(attachment.1?.contains("2026-12-31") == true)
        let plain = blocks.compactMap { block -> String? in
            if case .text(let spans) = block {
                return spans.compactMap { span -> String? in
                    if case .plain(let text, _) = span { return text }
                    return nil
                }.joined()
            }
            return nil
        }.joined()
        XCTAssertTrue(plain.contains("后续正文"))
        XCTAssertFalse(plain.contains("下载次数"))
    }
}

extension ThreadDetailParserTests {
    func testTrailingAttachmentIgnoresHiddenPopupDateAndKeepsDownloadCount() throws {
        let html = """
            <html><body><div id="wrap"><div id="postlist">
              <div id="post_2002"><table><tbody><tr>
                <td class="postauthor"><div class="postinfo"><a href="space.php?uid=101">A</a></div></td>
                <td class="postcontent">
                  <div class="postinfo"><strong><a><em>1</em></a></strong><div class="posterinfo"><div class="authorinfo"><em>发表于 2026-12-31 10:00</em></div></div></div>
                  <div class="defaultpost"><div class="postmessage">
                    <div class="t_msgfontfix"><table><tbody><tr><td class="t_msgfont">正文</td></tr></tbody></table></div>
                    <dl class="t_attachlist">
                      <dt><img src="images/attachicons/common.gif" /></dt>
                      <dd>
                        <p class="attachname">
                          <a href="attachment.php?aid=xyz" target="_blank" id="aid6193903">FourD4Y-unsigned.ipa</a>
                          (5.21 MB)
                          <div class="attach_popup" id="aid6193903_menu" style="display: none">
                            <div class="cornerlayger">
                              <p>下载次数: 9</p>
                              <p>2026-12-31 20:51</p>
                            </div>
                          </div>
                        </p>
                      </dd>
                    </dl>
                  </div></div>
                </td>
              </tr></tbody></table></div>
            </div></div></body></html>
            """
        let page = ThreadDetailParser.parse(html: html, tid: "2002")
        let blocks = try XCTUnwrap(page.floors.first?.blocks)
        let attachment = try XCTUnwrap(blocks.compactMap { block -> (String, String?)? in
            if case .attachment(_, let title, let description) = block { return (title, description) }
            return nil
        }.first)
        XCTAssertEqual(attachment.0, "FourD4Y-unsigned.ipa")
        XCTAssertEqual(attachment.1, "(5.21 MB), 下载次数: 9")
    }
}
