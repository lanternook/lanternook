import Foundation

struct PMDetail {
    let fromUid: Int
    let fromUsername: String
    let messages: [PMMessage]
    let currentPage: Int
    let totalPages: Int
    let formhash: String?
}

struct PMMessage: Identifiable {
    let id: Int
    let pmid: Int
    let author: String
    let authorUid: Int
    let authorAvatar: String?
    let postDate: String
    let content: String
    /// 富内容块（用于渲染私信里的论坛表情图片、链接、换行等）；旧解析结果为空时退回纯文本
    var blocks: [ContentBlock]? = nil
    let isSelf: Bool
}
