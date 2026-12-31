import UIKit

/// 论坛表情（41 个默认 + 16 个酷猴 + 24 个呆呆，共 61 个）的本地资源索引与渲染。
/// 图片取自 hipda-next-ng/emoji 模块（Resources/Emojis/*.png），发帖/私信输入时使用论坛原生代码。
struct ForumEmojiInfo {
    let code: String
    let key: String
}

enum EmojiManager {

    static let groupTitles = ["默认", "酷猴", "呆呆"]

    private static let defaultEmojis: [ForumEmojiInfo] = [
        ForumEmojiInfo(code: ":)", key: "default_smile"),
        ForumEmojiInfo(code: ":sweat:", key: "default_sweat"),
        ForumEmojiInfo(code: ":huffy:", key: "default_huffy"),
        ForumEmojiInfo(code: ":cry:", key: "default_cry"),
        ForumEmojiInfo(code: ":titter:", key: "default_titter"),
        ForumEmojiInfo(code: ":handshake:", key: "default_handshake"),
        ForumEmojiInfo(code: ":victory:", key: "default_victory"),
        ForumEmojiInfo(code: ":curse:", key: "default_curse"),
        ForumEmojiInfo(code: ":dizzy:", key: "default_dizzy"),
        ForumEmojiInfo(code: ":shutup:", key: "default_shutup"),
        ForumEmojiInfo(code: ":funk:", key: "default_funk"),
        ForumEmojiInfo(code: ":loveliness:", key: "default_loveliness"),
        ForumEmojiInfo(code: ":(", key: "default_sad"),
        ForumEmojiInfo(code: ":D", key: "default_biggrin"),
        ForumEmojiInfo(code: ":cool:", key: "default_cool"),
        ForumEmojiInfo(code: ":mad:", key: "default_mad"),
        ForumEmojiInfo(code: ":o", key: "default_shocked"),
        ForumEmojiInfo(code: ":P", key: "default_tongue"),
        ForumEmojiInfo(code: ":lol:", key: "default_lol"),
        ForumEmojiInfo(code: ":shy:", key: "default_shy"),
        ForumEmojiInfo(code: ":sleepy:", key: "default_sleepy"),
    ]

    private static let monkeyEmojis: [ForumEmojiInfo] = (0..<16).map { idx in
        ForumEmojiInfo(
            code: "{:2_\(41 + idx):}",
            key: String(format: "coolmonkey_%02d", idx + 1)
        )
    }

    private static let grapemanEmojis: [ForumEmojiInfo] = (0..<24).map { idx in
        ForumEmojiInfo(
            code: "{:3_\(57 + idx):}",
            key: String(format: "grapeman_%02d", idx + 1)
        )
    }

    static let groups: [[ForumEmojiInfo]] = [defaultEmojis, monkeyEmojis, grapemanEmojis]

    static let allEmojis: [ForumEmojiInfo] = defaultEmojis + monkeyEmojis + grapemanEmojis

    private static let byKey: [String: ForumEmojiInfo] = Dictionary(
        uniqueKeysWithValues: allEmojis.map { ($0.key, $0) }
    )

    private static let byCode: [String: ForumEmojiInfo] = Dictionary(
        uniqueKeysWithValues: allEmojis.map { ($0.code, $0) }
    )

    private static let imageCache = NSCache<NSString, UIImage>()

    static func info(forKey key: String) -> ForumEmojiInfo? {
        return byKey[key]
    }

    static func info(forCode code: String) -> ForumEmojiInfo? {
        return byCode[code]
    }

    static func image(forKey key: String, dark: Bool = false) -> UIImage? {
        guard let info = byKey[key] else { return nil }
        return image(for: info, dark: dark)
    }

    static func image(for info: ForumEmojiInfo, dark: Bool = false) -> UIImage? {
        let useDark = dark && !info.key.hasPrefix("default_")
        if useDark, let darkImage = loadImage(named: "\(info.key)_dark") {
            return darkImage
        }
        return loadImage(named: info.key)
    }

    private static func loadImage(named name: String) -> UIImage? {
        let cacheKey = name as NSString
        if let cached = imageCache.object(forKey: cacheKey) { return cached }
        var image: UIImage?
        if let url = Bundle.main.url(forResource: name, withExtension: "png") {
            image = UIImage(contentsOfFile: url.path)
        }
        if image == nil {
            image = UIImage(named: name)
        }
        if let image = image {
            imageCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    /// 把正文中的 `InlineSpan.emoji` 转成带图片附件的富文本；找不到资源时退回系统 emoji / 文字标记。
    static func attributedEmoji(
        key: String,
        rawSrc: String,
        font: UIFont,
        dark: Bool = UITraitCollection.current.userInterfaceStyle == .dark
    ) -> NSAttributedString {
        if let info = byKey[key], let image = image(for: info, dark: dark) {
            let side = ceil(font.pointSize + 4)
            let attachment = NSTextAttachment()
            attachment.image = image
            let y = ((font.capHeight - side) / 2.0) - 1.0
            attachment.bounds = CGRect(x: 0, y: y, width: side, height: side)
            let result = NSMutableAttributedString(attachment: attachment)
            result.addAttribute(.font, value: font, range: NSRange(location: 0, length: result.length))
            return result
        }
        let fallback = fallbackText(key: key, rawSrc: rawSrc)
        return NSAttributedString(string: fallback, attributes: [.font: font])
    }

    private static func fallbackText(key: String, rawSrc: String) -> String {
        let name = key.split(separator: "_").last.map(String.init) ?? key
        let mapped: [String: String] = [
            "smile": "😄", "lol": "😆", "biggrin": "😁", "tongue": "😛", "shy": "😊",
            "cool": "😎", "sad": "😢", "cry": "😭", "huffy": "😠", "angry": "😡",
            "shocked": "😱", "question": "❓", "handshake": "🤝", "victory": "✌️",
            "ok": "👌", "love": "❤️", "heart": "❤️", "wink": "😉", "sleep": "😴",
            "sweat": "😅", "titter": "😏", "scoff": "😒", "surprise": "😲", "cry2": "😭"
        ]
        if let emoji = mapped[name.lowercased()] { return emoji }
        if let info = byKey[key] { return info.code }
        if let info = byCode[key] { return info.code }
        if let slash = rawSrc.lastIndex(of: "/") {
            return "[\(rawSrc[rawSrc.index(after: slash)...])]"
        }
        return key.isEmpty ? "[表情]" : "[\(key)]"
    }
}
