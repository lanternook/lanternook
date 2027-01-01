import XCTest
@testable import CoreParser

final class ForumThreadLinkTests: XCTestCase {

    func testViewThreadLink_parsesTidAndPageWithEmptyQueryValue() throws {
        let link = ForumLinkParser.forumThreadLink(
            from: "https://www.4d4y.com/forum/viewthread.php?tid=3469094&extra=&page=1"
        )
        XCTAssertEqual(link, ForumThreadLink(tid: 3469094, page: 1, pid: nil))
    }

    func testOldHiPdaDomainAndProtocolRelativeAndRelativeLinks() throws {
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(from: "https://www.hi-pda.com/forum/viewthread.php?tid=1579403"),
            ForumThreadLink(tid: 1579403, page: nil, pid: nil)
        )
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(from: "//www.4d4y.com/forum/viewthread.php?tid=99&page=3"),
            ForumThreadLink(tid: 99, page: 3, pid: nil)
        )
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(from: "viewthread.php?tid=88&page=2"),
            ForumThreadLink(tid: 88, page: 2, pid: nil)
        )
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(from: "https://www.4d4y.com/forum/viewthread.php?tid=77&amp;page=2"),
            ForumThreadLink(tid: 77, page: 2, pid: nil)
        )
    }

    func testRedirectFindPostLink_carriesPidAndTid() throws {
        let link = ForumLinkParser.forumThreadLink(
            from: "https://www.4d4y.com/forum/redirect.php?goto=findpost&pid=75075707&ptid=3482882"
        )
        XCTAssertEqual(link, ForumThreadLink(tid: 3482882, page: nil, pid: 75075707))
    }

    func testNonForumOrNonThreadLinks_areRejected() throws {
        XCTAssertNil(ForumLinkParser.forumThreadLink(from: "https://example.com/forum/viewthread.php?tid=1"))
        XCTAssertNil(ForumLinkParser.forumThreadLink(from: "https://4d4y.com.evil.example/forum/viewthread.php?tid=1"))
        XCTAssertNil(ForumLinkParser.forumThreadLink(from: "https://www.4d4y.com/forum/forumdisplay.php?fid=2"))
        XCTAssertNil(ForumLinkParser.forumThreadLink(from: "mailto:hi@4d4y.com"))
        XCTAssertNil(ForumLinkParser.forumThreadLink(from: "https://www.4d4y.com/forum/viewthread.php?tid=abc"))
    }

    func testClipboardOrShareText_extractsFirstForumThreadLink() throws {
        let text = "【不再羡慕安卓客户端】 https://www.4d4y.com/forum/viewthread.php?tid=3482882&extra=&page=2，快来看看"
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(in: text),
            ForumThreadLink(tid: 3482882, page: 2, pid: nil)
        )
        let oldDomainText = "分享一个帖子 https://www.hi-pda.com/forum/viewthread.php?tid=1579403 来自4D4Y"
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(in: oldDomainText),
            ForumThreadLink(tid: 1579403, page: nil, pid: nil)
        )
        let relativeText = "复制这条链接 viewthread.php?tid=88&page=2 打开"
        XCTAssertEqual(
            ForumLinkParser.forumThreadLink(in: relativeText),
            ForumThreadLink(tid: 88, page: 2, pid: nil)
        )
        XCTAssertNil(ForumLinkParser.forumThreadLink(in: "随便一段没有链接的文字"))
        XCTAssertNil(ForumLinkParser.forumThreadLink(in: "https://example.com/forum/viewthread.php?tid=1"))
    }
}
