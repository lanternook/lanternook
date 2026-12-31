import Foundation

struct ForumPost: Codable {
    let pid: Int
    let author: String
    let authorUid: Int
    let authorAvatar: String?
    let postDate: String
    let content: String
    let images: [String]
    let floorNumber: Int
    let title: String?
    let viewCount: Int
    /// 楼层编辑/状态提示（如「本帖最后由 xxx 于 2026-8-8 10:09 编辑」）
    let postStatus: String?
    /// hipda-next-ng core-parser 解析出的富内容块；nil 表示走旧的纯文本格式化（旧缓存 / 兜底解析）。
    let blocks: [ContentBlock]?

    init(pid: Int, author: String, authorUid: Int, authorAvatar: String?, postDate: String, content: String, images: [String], floorNumber: Int, title: String? = nil, viewCount: Int = 0, postStatus: String? = nil, blocks: [ContentBlock]? = nil) {
        self.pid = pid
        self.author = author
        self.authorUid = authorUid
        self.authorAvatar = authorAvatar
        self.postDate = postDate
        self.content = content
        self.images = images
        self.floorNumber = floorNumber
        self.title = title
        self.viewCount = viewCount
        self.postStatus = postStatus
        self.blocks = blocks
    }
}
