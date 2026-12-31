import XCTest
import SwiftSoup
@testable import CoreParser

/// 用 hipda-next-ng 仓库自带的真机脱敏样本验证 Swift 移植与 NG 行为一致。
final class RealSampleTests: XCTestCase {

    /// 样本目录：优先环境变量 NG_SAMPLES_DIR，其次从当前文件向上寻找兄弟仓库 hipda-next-ng。
    private var samplesDir: String {
        if let env = ProcessInfo.processInfo.environment["NG_SAMPLES_DIR"], !env.isEmpty {
            return env.hasSuffix("/") ? env : env + "/"
        }
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("hipda-next-ng/hipda/src/test/resources/samples/thread_detail")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate.path + "/"
            }
            dir = dir.deletingLastPathComponent()
        }
        return ""
    }

    private func loadSample(_ name: String) throws -> String {
        let path = samplesDir + name
        if path.isEmpty { throw XCTSkip("set NG_SAMPLES_DIR to hipda-next-ng samples/thread_detail") }
        guard let html = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw XCTSkip("sample not found: \(path)")
        }
        return html
    }

    private func plainText(_ blocks: [ContentBlock]) -> String {
        var out = ""
        for block in blocks {
            if case .text(let spans) = block {
                for span in spans {
                    if case .plain(let text, _) = span { out += text }
                }
            }
        }
        return out
    }

    func testRealSampleThreadP1_extractsPageFloorsAttachmentsSmiliesQuotesWithoutMutatingDom() throws {
        let html = try loadSample("thread_p1.html")
        let doc = try SwiftSoup.parse(html)
        let beforeHtml = try doc.outerHtml()
        let page = ThreadDetailParser.parse(doc: doc, tid: "2602293")
        XCTAssertEqual(beforeHtml, try doc.outerHtml(), "parser must never mutate caller Document DOM")

        XCTAssertTrue(page.hasPostList)
        XCTAssertEqual(page.tid, "2602293")
        XCTAssertEqual(page.fid, 2)
        XCTAssertEqual(page.page, 1)
        XCTAssertEqual(page.lastPage, 10)
        XCTAssertEqual(page.floors.count, 50)
        XCTAssertTrue(page.title.contains("发帖原则"), "title was: \(page.title)")

        // 1 楼
        let floor1 = page.floors[0]
        XCTAssertEqual(floor1.floor, 1)
        XCTAssertEqual(floor1.postId, "53528033")
        XCTAssertEqual(floor1.page, 1)
        XCTAssertFalse(floor1.isWarned)
        XCTAssertNil(floor1.postStatus)
        XCTAssertEqual(floor1.signature, "& TBW")
        XCTAssertEqual(floor1.images.count, 1)
        var floor1Kinds: [String] = []
        for block in floor1.blocks {
            switch block {
            case .text: floor1Kinds.append("Text")
            case .image: floor1Kinds.append("Image")
            case .code: floor1Kinds.append("Code")
            case .quote: floor1Kinds.append("Quote")
            case .goToFloor: floor1Kinds.append("GoToFloor")
            case .attachment: floor1Kinds.append("Attachment")
            case .notice: floor1Kinds.append("Notice")
            }
        }
        XCTAssertEqual(floor1Kinds, ["Text", "Image", "Text"])
        if case .image(let fullUrl, let thumbUrl, let size) = floor1.blocks[1] {
            XCTAssertEqual(fullUrl, "https://img02.4d4y.com/forum/attachments/day_191007/19100712232dcaeb32ca60666a.png")
            XCTAssertNil(thumbUrl)
            XCTAssertEqual(size, 3604)
        } else {
            XCTFail("expected image block")
        }
        let redSpans = floor1.blocks.flatMap { block -> [InlineSpan] in
            if case .text(let spans) = block { return spans }
            return []
        }.compactMap { span -> TextFormat? in
            if case .plain(_, let format) = span, format.rawColor == "#ff0000" { return format }
            return nil
        }
        XCTAssertFalse(redSpans.isEmpty, "floor 1 should preserve rawColor #ff0000")

        // 2 楼
        let floor2 = page.floors[1]
        XCTAssertEqual(floor2.floor, 2)
        XCTAssertEqual(floor2.postId, "53528035")
        XCTAssertEqual(floor2.postStatus, "本帖最后由 4d4z 于 2026-8-8 10:09 编辑")
        XCTAssertFalse(plainText(floor2.blocks).contains("本帖最后由 4d4z"), "i.pstatus must not leak into content blocks")

        // 表情键归一化
        var smileyKeys = Set<String>()
        for floor in page.floors {
            for block in floor.blocks {
                if case .text(let spans) = block {
                    for span in spans {
                        if case .emoji(let key, _) = span { smileyKeys.insert(key) }
                    }
                }
            }
        }
        XCTAssertEqual(smileyKeys, Set(["default_lol", "coolmonkey_01", "grapeman_08", "grapeman_18"]))

        // 锁定楼层 / 引用 / 跳楼
        let hasLockedNotice = page.floors.contains { floor in
            floor.blocks.contains { block in
                if case .notice(let message) = block { return message.contains("作者被禁止或删除") }
                return false
            }
        }
        XCTAssertTrue(hasLockedNotice)
        let hasQuote = page.floors.contains { floor in
            floor.blocks.contains { block in
                if case .quote(_, _, _, let targetTid, let targetPid) = block {
                    return targetPid == "53529418" && targetTid == "2602293"
                }
                return false
            }
        }
        XCTAssertTrue(hasQuote)
        let hasGoToFloor = page.floors.contains { floor in
            floor.blocks.contains { block in
                if case .goToFloor(_, _, let targetPid, let targetFloor, _) = block {
                    return targetFloor == 44 && targetPid == "53529231"
                }
                return false
            }
        }
        XCTAssertTrue(hasGoToFloor)
    }

    func testRealSampleFloor49Quote_stripsAnchorAndBrokenBbcodeSuffixFromAuthorAndTime() throws {
        let html = try loadSample("thread_p1.html")
        let doc = try SwiftSoup.parse(html)
        let beforeHtml = try doc.outerHtml()
        let page = ThreadDetailParser.parse(doc: doc, tid: "2602293")
        XCTAssertEqual(beforeHtml, try doc.outerHtml())

        guard let floor49 = page.findFloor(postId: "53529463") else {
            return XCTFail("floor 49 not found")
        }
        XCTAssertEqual(floor49.floor, 49)
        let quotes = floor49.blocks.compactMap { block -> (String, String?, String?, String?, String?)? in
            if case .quote(let authorAndTime, _, _, let targetTid, let targetPid) = block {
                return (authorAndTime, targetTid, targetPid, ContentBlock.quoteAuthor(from: authorAndTime), ContentBlock.quoteTime(from: authorAndTime))
            }
            return nil
        }
        XCTAssertEqual(quotes.count, 1)
        XCTAssertEqual(quotes[0].1, "2602293")
        XCTAssertEqual(quotes[0].2, "53529418")
        XCTAssertEqual(quotes[0].0, "p84102 发表于 21:17")
        XCTAssertEqual(quotes[0].3, "p84102")
        XCTAssertEqual(quotes[0].4, "21:17")
        XCTAssertFalse(quotes[0].4?.contains("[img]") ?? true)
        XCTAssertFalse(quotes[0].4?.contains("back.gif") ?? true)
    }

    func testRealSampleThreadP2_decodesDoubleEscapedEmojiAndNotices() throws {
        let html = try loadSample("thread_p2.html")
        let doc = try SwiftSoup.parse(html)
        let beforeHtml = try doc.outerHtml()
        let page = ThreadDetailParser.parse(doc: doc, tid: "2602293")
        XCTAssertEqual(beforeHtml, try doc.outerHtml())

        XCTAssertTrue(page.hasPostList)
        XCTAssertEqual(page.page, 2)
        XCTAssertEqual(page.lastPage, 10)
        XCTAssertEqual(page.floors.count, 50)

        let floor51 = page.floors[0]
        XCTAssertEqual(floor51.floor, 51)
        XCTAssertEqual(floor51.postId, "53529502")
        let text51 = plainText(floor51.blocks)
        XCTAssertTrue(text51.contains("好的\u{1F44C}"), "got: \(text51.prefix(200))")
        XCTAssertFalse(text51.contains("&#128076;"))

        var smileyKeys = Set<String>()
        for floor in page.floors {
            for block in floor.blocks {
                if case .text(let spans) = block {
                    for span in spans {
                        if case .emoji(let key, _) = span { smileyKeys.insert(key) }
                    }
                }
            }
        }
        XCTAssertEqual(smileyKeys, Set(["coolmonkey_16"]))
        let noticeFloors = page.floors.filter { floor in
            floor.blocks.contains { block in
                if case .notice = block { return true }
                return false
            }
        }
        XCTAssertEqual(noticeFloors.count, 4)
    }

    func testRealSampleThreadAuthorOnly_parsesSinglePageQuotesAndGoToFloors() throws {
        let html = try loadSample("thread_author_only.html")
        let doc = try SwiftSoup.parse(html)
        let beforeHtml = try doc.outerHtml()
        let page = ThreadDetailParser.parse(doc: doc, tid: "2602293")
        XCTAssertEqual(beforeHtml, try doc.outerHtml())

        XCTAssertTrue(page.hasPostList)
        XCTAssertEqual(page.page, 1)
        XCTAssertEqual(page.lastPage, 1)
        XCTAssertEqual(page.floors.count, 15)
        let allBlocks = page.floors.flatMap { $0.blocks }
        let quoteCount = allBlocks.filter { block in
            if case .quote = block { return true }
            return false
        }.count
        XCTAssertEqual(quoteCount, 4)
        let goToFloorCount = allBlocks.filter { block in
            if case .goToFloor = block { return true }
            return false
        }.count
        XCTAssertGreaterThanOrEqual(goToFloorCount, 8)
    }
}