import Foundation

// MARK: - Small regex helper (NSRegularExpression so it works on iOS 14+)

final class RegexMatcher {
    let regex: NSRegularExpression

    init?(_ pattern: String, options: NSRegularExpression.Options = []) {
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        self.regex = compiled
    }

    func matches(_ text: String) -> [NSTextCheckingResult] {
        regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text))
    }

    func firstMatch(_ text: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text))
    }

    func matchesFully(_ text: String) -> Bool {
        guard let match = firstMatch(text) else { return false }
        return match.range.location == 0 && match.range.length == (text as NSString).length
    }

    func replaceAll(_ text: String, with template: String) -> String {
        regex.stringByReplacingMatches(
            in: text,
            options: [],
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template
        )
    }
}

// MARK: - Discuz! 7.2 double-escaped numeric entity decoder

/// 对应 NG `DiscuzTextDecoder`。
/// Discuz! 7.2 在 GBK 站点会把补充平面 Emoji 等二次转义为 `&amp;#128512;`，
/// 经 HTML 解析后文本中仍残留 `&#128512;` / `&#x1F600;`；本解码器只解数字实体。
enum DiscuzTextDecoder {

    private static let numericEntityRegex = RegexMatcher("&#(?:([0-9]+)|[xX]([0-9a-fA-F]+));")

    static func decodeDoubleEscapedEntities(_ text: String) -> String {
        guard text.contains("&#"), let matcher = numericEntityRegex else { return text }
        let ns = text as NSString
        let all = matcher.matches(text)
        guard !all.isEmpty else { return text }

        var result = ""
        result.reserveCapacity(text.count)
        var cursor = 0
        for match in all {
            if match.range.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let decRange = match.range(at: 1)
            let hexRange = match.range(at: 2)
            var codePoint: UInt32?
            if decRange.location != NSNotFound {
                codePoint = UInt32(ns.substring(with: decRange), radix: 10)
            } else if hexRange.location != NSNotFound {
                codePoint = UInt32(ns.substring(with: hexRange), radix: 16)
            }
            if let cp = codePoint, isValidDecodedCodePoint(cp), let scalar = UnicodeScalar(cp) {
                result.append(Character(scalar))
            } else {
                result += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        }
        return result
    }

    private static func isValidDecodedCodePoint(_ value: UInt32) -> Bool {
        value >= 1 && value <= 0x10FFFF && !(value >= 0xD800 && value <= 0xDFFF)
    }
}

// MARK: - String helpers (Kotlin-like semantics)

extension String {
    /// Kotlin `substringBefore(delimiter)`：找不到时返回原串。
    func discuzBefore(_ delimiter: String) -> String {
        guard let range = range(of: delimiter) else { return self }
        return String(self[..<range.lowerBound])
    }

    /// Kotlin `substringAfterLast(delimiter)`：找不到时返回原串。
    func discuzAfterLast(_ delimiter: String) -> String {
        guard let range = range(of: delimiter, options: .backwards) else { return self }
        return String(self[range.upperBound...])
    }

    /// Kotlin `trimEnd(' ')`：只去 ASCII 空格。
    func discuzTrimEndSpace() -> String {
        var s = self
        while s.last == " " { s.removeLast() }
        return s
    }

    /// Kotlin `trimStart(' ')`：只去 ASCII 空格。
    func discuzTrimStartSpace() -> String {
        var s = self
        while s.first == " " { s.removeFirst() }
        return s
    }

    var discuzTrimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var discuzIsBlank: Bool {
        discuzTrimmed.isEmpty
    }
}

// MARK: - Discuz URL helper (ported subset of NG DiscuzUrlHelper)

enum DiscuzUrlHelper {

    static let avatarSuffixMiddle = "_avatar_middle.jpg"
    private static let avatarUidPadLength = 9

    /// 截取 `start` 与 `end` 之间的子串（对齐旧 Utils.getMiddleString）。
    static func middleString(_ source: String?, _ start: String, _ end: String = "") -> String {
        guard let source = source, !source.isEmpty, !start.isEmpty else { return "" }
        guard let startRange = source.range(of: start) else { return "" }
        let contentStart = startRange.upperBound
        guard !end.isEmpty else {
            return String(source[contentStart...])
        }
        let tail = source[contentStart...]
        if let endRange = tail.range(of: end) {
            return String(tail[..<endRange.lowerBound])
        }
        return String(tail)
    }

    /// 从 URL 或查询串中按完整参数名提取非空值（忽略 `#`，兼容 `&amp;` 与 `;` 分隔）。
    static func extractQueryParam(_ url: String?, _ name: String) -> String? {
        guard let url = url, !url.discuzIsBlank, !name.isEmpty else { return nil }
        let withoutFragment = url.discuzBefore("#")
        let query: String
        if let qIndex = withoutFragment.firstIndex(of: "?") {
            query = String(withoutFragment[withoutFragment.index(after: qIndex)...])
        } else {
            query = withoutFragment
        }
        if query.isEmpty { return nil }
        let normalized = query.replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
        let pairs = normalized.split(separator: "&").flatMap { $0.split(separator: ";") }
        for pair in pairs {
            guard let eq = pair.firstIndex(of: "="), eq > pair.startIndex else { continue }
            let key = String(pair[..<eq]).discuzTrimmed
            if key.caseInsensitiveCompare(name) == .orderedSame {
                let value = String(pair[pair.index(after: eq)...]).discuzTrimmed
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    /// 按 Discuz! UCenter 9 位补零规则计算中等头像相对路径。
    static func avatarRelativePathForUid(_ uid: String?) -> String? {
        guard let raw = uid else { return nil }
        let trimmed = raw.discuzTrimmed
        if trimmed.isEmpty || trimmed.count > avatarUidPadLength { return nil }
        if !trimmed.allSatisfy({ $0 >= "0" && $0 <= "9" }) { return nil }
        let padded = String(repeating: "0", count: avatarUidPadLength - trimmed.count) + trimmed
        func slice(_ from: Int, _ to: Int) -> String {
            let start = padded.index(padded.startIndex, offsetBy: from)
            let end = padded.index(padded.startIndex, offsetBy: to)
            return String(padded[start..<end])
        }
        return "\(slice(0, 3))/\(slice(3, 5))/\(slice(5, 7))/\(slice(7, 9))\(avatarSuffixMiddle)"
    }

    static func avatarUrlForUid(_ uid: String?, _ avatarBaseUrl: String? = nil) -> String? {
        guard let relative = avatarRelativePathForUid(uid) else { return nil }
        let base = avatarBaseUrl?.discuzTrimmed ?? ""
        if base.isEmpty { return relative }
        return base.hasSuffix("/") ? base + relative : base + "/" + relative
    }

    static func isValidId(_ id: String?) -> Bool {
        guard let trimmed = id?.discuzTrimmed, let value = Int(trimmed) else { return false }
        return value > 0
    }

    static func parseIntOrZero(_ raw: String?) -> Int {
        guard let raw = raw?.discuzTrimmed else { return 0 }
        return Int(raw) ?? 0
    }

    static func extractFirstIntOrZero(_ raw: String?) -> Int {
        guard let raw = raw, !raw.isEmpty else { return 0 }
        let digits = raw.filter { $0 >= "0" && $0 <= "9" }
        return Int(digits) ?? 0
    }

    /// 相对地址按论坛根地址补全（对应 NG `resolveForumUrl`）。
    static func resolveForumUrl(_ url: String, _ forumBaseUrl: String?) -> String {
        if url.isEmpty || url.contains("://") || url.lowercased().hasPrefix("data:") {
            return url
        }
        if url.hasPrefix("//") {
            return "https:" + url
        }
        let base = forumBaseUrl?.discuzTrimmed ?? ""
        if base.isEmpty { return url }
        if url.hasPrefix("/") {
            if let origin = extractOrigin(base) {
                return origin + url
            }
        }
        let normalizedBase = base.hasSuffix("/") ? base : base + "/"
        return normalizedBase + url.discuzTrimStartSlash()
    }

    static func extractOrigin(_ baseUrl: String) -> String? {
        guard let schemeRange = baseUrl.range(of: "://") else { return nil }
        let searchStart = baseUrl.index(schemeRange.upperBound, offsetBy: 0)
        if let slash = baseUrl[searchStart...].firstIndex(of: "/") {
            return String(baseUrl[..<slash])
        }
        return baseUrl
    }

    /// 规范链接 URL（对应 NG `normalizeLinkUrl`）。
    static func normalizeLinkUrl(_ rawUrl: String, isSmallFont: Bool, forumBaseUrl: String?) -> String {
        var url = rawUrl.discuzTrimmed
        if url.isEmpty { return "" }
        if isSmallFont && url.contains(".hi-pda.com") {
            url = url.replacingOccurrences(of: ".hi-pda.com", with: ".4d4y.com")
        }
        let lower = url.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("javascript:") {
            return url
        }
        if lower.hasPrefix("//") {
            return "https:" + url
        }
        if isRelativeSiteUrl(lower) {
            return resolveForumUrl(url, forumBaseUrl)
        }
        return "https://" + url
    }

    static func isRelativeSiteUrl(_ lowerUrl: String) -> Bool {
        if lowerUrl.hasPrefix("/") || lowerUrl.hasPrefix("./") || lowerUrl.hasPrefix("../")
            || lowerUrl.hasPrefix("?") || lowerUrl.hasPrefix("#") {
            return true
        }
        let pathBeforeQuery = lowerUrl.discuzBefore("?").discuzBefore("#")
        return !pathBeforeQuery.contains("/") && pathBeforeQuery.hasSuffix(".php")
    }
}

extension String {
    /// 去掉开头的 `/`（对应 Kotlin `trimStart('/')`）。
    func discuzTrimStartSlash() -> String {
        var s = self
        while s.hasPrefix("/") { s.removeFirst() }
        return s
    }
}