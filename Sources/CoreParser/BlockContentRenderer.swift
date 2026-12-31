import UIKit

/// 把 core-parser 产出的 `[ContentBlock]` 渲染成 `NSAttributedString`，供帖子列表的 UILabel 直接显示。
/// 仅使用 iOS 14 可用的 UIKit API；不依赖任何第三方库。
final class BlockContentRenderer {

    struct Style {
        var font: UIFont = .systemFont(ofSize: 15)
        var textColor: UIColor = Theme.bodyText
        var secondaryTextColor: UIColor = Theme.secondaryText
        var linkColor: UIColor = Theme.linkText
        var codeFont: UIFont = .monospacedSystemFont(ofSize: 14, weight: .regular)
        var codeBackground: UIColor = Theme.muted
        var lineSpacing: CGFloat = 4
    }

    /// 与 ContentFormatter.default 保持一致：每次渲染都读取用户当前的阅读设置。
    static var `default`: Style {
        var style = Style()
        let size = ReadingSettings.shared.fontSize
        style.font = .systemFont(ofSize: size)
        style.codeFont = .monospacedSystemFont(ofSize: max(11, size - 1), weight: .regular)
        style.lineSpacing = ReadingSettings.shared.lineSpacing
        return style
    }

    // MARK: - Entry

    static func render(_ blocks: [ContentBlock], style: Style = BlockContentRenderer.default) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var previousWasImage = false
        for block in blocks {
            let piece = renderBlock(block, style: style)
            let isImage = isImageBlock(block)
            if isImage {
                // 图片交给 PostCell 的图片区单独展示，这里不占位
                previousWasImage = true
                continue
            }
            if piece.length > 0 {
                if out.length > 0 {
                    let needsBlankLine: Bool
                    switch block {
                    case .code, .quote, .goToFloor, .attachment, .notice:
                        needsBlankLine = true
                    default:
                        needsBlankLine = previousWasImage
                    }
                    out.append(NSAttributedString(string: needsBlankLine ? "\n" : "", attributes: baseAttributes(style)))
                }
                out.append(piece)
                previousWasImage = false
            }
        }
        return out
    }

    /// 从内容块中按顺序收集图片地址（用于替换旧的纯文本正则提图）。
    /// 返回 (展示用缩略图, 点开后的原图)。
    static func imagePairs(from blocks: [ContentBlock]) -> [(display: String, full: String)] {
        var result: [(display: String, full: String)] = []
        for block in blocks {
            if case .image(let fullUrl, let thumbUrl, _) = block {
                let full = fullUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !full.isEmpty else { continue }
                let display = (thumbUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                result.append((display: display.isEmpty ? full : display, full: full))
            }
        }
        return result
    }

    private static func isImageBlock(_ block: ContentBlock) -> Bool {
        if case .image = block { return true }
        return false
    }

    // MARK: - Block rendering

    private static func baseAttributes(_ style: Style) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing
        paragraph.paragraphSpacing = 0
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: style.font,
            .foregroundColor: style.textColor,
            .paragraphStyle: paragraph
        ]
    }

    private static func renderBlock(_ block: ContentBlock, style: Style) -> NSAttributedString {
        switch block {
        case .text(let spans):
            return renderText(spans: spans, style: style)

        case .code(let code):
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = style.lineSpacing
            paragraph.headIndent = 8
            paragraph.firstLineHeadIndent = 8
            paragraph.tailIndent = -8
            let attrs: [NSAttributedString.Key: Any] = [
                .font: style.codeFont,
                .foregroundColor: style.textColor,
                .backgroundColor: style.codeBackground,
                .paragraphStyle: paragraph
            ]
            return NSAttributedString(string: code, attributes: attrs)

        case .quote(let authorAndTime, _, let contentText, _, _):
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = style.lineSpacing
            paragraph.headIndent = 10
            paragraph.firstLineHeadIndent = 10
            paragraph.paragraphSpacing = 2
            let result = NSMutableAttributedString()
            if !authorAndTime.isEmpty {
                result.append(NSAttributedString(string: "▎\(authorAndTime)\n", attributes: [
                    .font: UIFont.systemFont(ofSize: max(11, style.font.pointSize - 2), weight: .medium),
                    .foregroundColor: style.secondaryTextColor,
                    .paragraphStyle: paragraph
                ]))
            }
            result.append(NSAttributedString(string: "▎\(contentText)", attributes: [
                .font: UIFont.systemFont(ofSize: max(11, style.font.pointSize - 1)),
                .foregroundColor: style.secondaryTextColor,
                .paragraphStyle: paragraph
            ]))
            return result

        case .goToFloor(let label, _, _, _, _):
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = style.lineSpacing
            return NSAttributedString(string: "↪ \(label)", attributes: [
                .font: UIFont.systemFont(ofSize: max(11, style.font.pointSize - 2), weight: .medium),
                .foregroundColor: style.linkColor,
                .paragraphStyle: paragraph
            ])

        case .attachment(let url, let title, let description):
            var text = "📎 \(title)"
            if let description = description, !description.isEmpty {
                text += " \(description)"
            }
            var attrs = baseAttributes(style)
            attrs[.foregroundColor] = style.linkColor
            if !url.isEmpty {
                attrs[.link] = url
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            return NSAttributedString(string: text, attributes: attrs)

        case .notice(let message):
            var attrs = baseAttributes(style)
            attrs[.foregroundColor] = style.secondaryTextColor
            attrs[.font] = UIFont.italicSystemFont(ofSize: max(11, style.font.pointSize - 2))
            return NSAttributedString(string: message, attributes: attrs)

        case .image:
            return NSAttributedString(string: "")
        }
    }

    private static func renderText(spans: [InlineSpan], style: Style) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for span in spans {
            switch span {
            case .plain(let text, let format):
                var attrs = baseAttributes(style)
                attrs[.font] = font(base: style.font, format: format)
                if let rawColor = format.rawColor, let color = adaptiveColor(rawColor, style: style) {
                    attrs[.foregroundColor] = color
                }
                if format.underline {
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                if format.strikethrough {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                result.append(NSAttributedString(string: text, attributes: attrs))

            case .link(let label, let url, let isSmallFont):
                var attrs = baseAttributes(style)
                var format = TextFormat.plain
                format.smallFont = isSmallFont
                attrs[.font] = font(base: style.font, format: format)
                attrs[.foregroundColor] = style.linkColor
                if !url.isEmpty {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: label, attributes: attrs))

            case .email(let email):
                var attrs = baseAttributes(style)
                attrs[.foregroundColor] = style.linkColor
                attrs[.link] = "mailto:\(email)"
                result.append(NSAttributedString(string: email, attributes: attrs))

            case .emoji(let normalizedKey, let rawSrc):
                var attrs = baseAttributes(style)
                attrs[.font] = style.font
                result.append(NSAttributedString(string: emojiText(key: normalizedKey, rawSrc: rawSrc), attributes: attrs))

            case .smallImage(let key, _):
                var attrs = baseAttributes(style)
                attrs[.font] = UIFont.systemFont(ofSize: max(10, style.font.pointSize - 3))
                attrs[.foregroundColor] = style.secondaryTextColor
                let label = key == ThreadDetailParser.smallImageWinKey ? "[win]" : "[图片]"
                result.append(NSAttributedString(string: label, attributes: attrs))

            case .lineBreak:
                result.append(NSAttributedString(string: "\n", attributes: baseAttributes(style)))
            }
        }
        return result
    }

    // MARK: - Helpers

    private static func font(base: UIFont, format: TextFormat) -> UIFont {
        var size = base.pointSize
        if format.smallFont {
            size = max(10, size * 0.82)
        }
        if format.bold || format.italic {
            var traits: UIFontDescriptor.SymbolicTraits = []
            if format.bold { traits.insert(.traitBold) }
            if format.italic { traits.insert(.traitItalic) }
            let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
            if let descriptor = descriptor {
                return UIFont(descriptor: descriptor, size: size)
            }
        }
        return base.withSize(size)
    }

    /// Discuz 的 <font color="..."> 原样透传下来，这里做容错解析；
    /// 深色主题下过暗的颜色（例如正文里写的 color="black"）会提亮，避免看不见。
    static func adaptiveColor(_ raw: String, style: Style) -> UIColor? {
        guard let parsed = parseColor(raw) else { return nil }
        var white: CGFloat = 0
        var alpha: CGFloat = 1
        guard parsed.getWhite(&white, alpha: &alpha) else { return parsed }
        // 仅当页面用深色底时才提亮暗色文字；浅色底则把过亮的颜色压暗
        var bgWhite: CGFloat = 0
        var bgAlpha: CGFloat = 1
        let resolvedBg = style.textColor.resolvedColor(with: UITraitCollection.current)
        _ = resolvedBg.getWhite(&bgWhite, alpha: &bgAlpha)
        if bgWhite > 0.6 && white < 0.35 {
            return parsed.withAlphaComponent(0.55)
        }
        if bgWhite < 0.4 && white > 0.85 {
            return parsed.withAlphaComponent(0.45)
        }
        return parsed
    }

    static func parseColor(_ raw: String) -> UIColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return nil }

        let named: [String: UIColor] = [
            "black": .black, "white": .white, "red": .systemRed, "blue": .systemBlue,
            "green": .systemGreen, "yellow": .systemYellow, "gray": .systemGray,
            "grey": .systemGray, "purple": .systemPurple, "orange": .systemOrange,
            "brown": .brown, "pink": .systemPink, "cyan": .cyan, "magenta": .magenta
        ]
        if let color = named[trimmed] { return color }

        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            if hex.count == 3 {
                let chars = Array(hex)
                let expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
                return colorFromHex(expanded)
            }
            if hex.count == 6 || hex.count == 8 {
                return colorFromHex(hex)
            }
        }
        // rgb(r,g,b) 形式直接忽略，交给默认颜色
        return nil
    }

    private static func colorFromHex(_ hex: String) -> UIColor? {
        guard let value = UInt64(hex, radix: 16) else { return nil }
        if hex.count == 6 {
            return UIColor(
                red: CGFloat((value & 0xFF0000) >> 16) / 255.0,
                green: CGFloat((value & 0x00FF00) >> 8) / 255.0,
                blue: CGFloat(value & 0x0000FF) / 255.0,
                alpha: 1.0
            )
        }
        if hex.count == 8 {
            return UIColor(
                red: CGFloat((value & 0xFF000000) >> 24) / 255.0,
                green: CGFloat((value & 0x00FF0000) >> 16) / 255.0,
                blue: CGFloat((value & 0x0000FF00) >> 8) / 255.0,
                alpha: CGFloat(value & 0x000000FF) / 255.0
            )
        }
        return nil
    }

    /// core-parser 已经归一化出 `default_smile` / `coolmonkey_01` 这类 key；
    /// UILabel 没法内嵌网络图片，常见表情映射成系统 emoji，其余显示为文字标记。
    private static func emojiText(key: String, rawSrc: String) -> String {
        let name = key.split(separator: "_").last.map(String.init) ?? key
        let mapped: [String: String] = [
            "smile": "😄", "lol": "😆", "biggrin": "😁", "tongue": "😛", "shy": "😊",
            "cool": "😎", "sad": "😢", "cry": "😭", "huffy": "😠", "angry": "😡",
            "shocked": "😱", "question": "❓", "handshake": "🤝", "victory": "✌️",
            "ok": "👌", "love": "❤️", "heart": "❤️", "wink": "😉", "sleep": "😴",
            "sweat": "😅", "titter": "😏", "scoff": "😒", "surprise": "😲", "cry2": "😭"
        ]
        if let emoji = mapped[name.lowercased()] { return emoji }
        // 未知表情：用方括号保留来源文件名，至少不丢信息
        let fallback = key.isEmpty ? rawSrc.discuzAfterLastSlash : key
        return "[\(fallback)]"
    }
}

private extension String {
    var discuzAfterLastSlash: String {
        if let idx = lastIndex(of: "/") { return String(self[index(after: idx)...]) }
        return self
    }
}