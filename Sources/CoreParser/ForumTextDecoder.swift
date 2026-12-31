import Foundation
#if canImport(Darwin)
import CoreFoundation
#endif

/// 论坛页面编码解码器。
///
/// 4D4Y / Discuz 站点返回 GBK（charset=GBK）页面。旧壳里写的
/// `CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x80000631))` 把
/// **NSStringEncoding** 的值（带 0x80000000 位）当成 **CFStringEncoding** 传入，
/// 在 iOS 上拿到的是无效编码，解码失败后一路跌到 windowsCP1252，整页中文变成
/// “ÓÐÈËÖªµÀ” 这类乱码（标题、作者、时间、正文全花）。
///
/// 这里统一用正确的 CFStringEncoding 常量转换：
///   - kCFStringEncodingGB_18030_2000 = 0x0632
///   - kCFStringEncodingGBK_95        = 0x0631
///   - kCFStringEncodingGB_2312_80    = 0x0630
/// 并带字节级修复兜底：GBK 页面里混入个别非法字节（比如新版客户端粘贴的
/// UTF-8 emoji 原始字节）时，严格解码会整页失败，这里把非法序列替换成 '?'
/// 后再解码，只损坏那一个字符而不连累整页。
enum ForumTextDecoder {

    // MARK: - Encodings

    private static func makeEncoding(cfRaw: UInt32, fallbackNS: UInt) -> String.Encoding {
        #if canImport(Darwin)
        let ns = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfRaw))
        if ns != 0 && ns != UInt.max && ns != UInt(kCFStringEncodingInvalidId) {
            return String.Encoding(rawValue: ns)
        }
        #endif
        return String.Encoding(rawValue: fallbackNS)
    }

    /// GB18030-2000（GBK 的超集，能解四字节扩展汉字）
    static let gb18030: String.Encoding = makeEncoding(cfRaw: 0x0632, fallbackNS: 0x80000632)
    /// GBK-95
    static let gbk: String.Encoding = makeEncoding(cfRaw: 0x0631, fallbackNS: 0x80000631)
    /// GB2312-80
    static let gb2312: String.Encoding = makeEncoding(cfRaw: 0x0630, fallbackNS: 0x80000630)

    /// 依次尝试的候选编码（去重）。
    static var gbCandidates: [String.Encoding] {
        var list: [String.Encoding] = []
        for enc in [gb18030, gbk, gb2312] {
            if enc.rawValue != 0 && !list.contains(enc) {
                list.append(enc)
            }
        }
        return list
    }

    // MARK: - Public API

    /// 解码论坛 HTML 字节流：UTF-8 严格成功 → 返回；否则依次用 GB18030/GBK/GB2312 严格解码；
    /// 都失败则做 GBK 字节级修复后再解；最终兜底为 UTF-8 替换非法字节（不会返回 nil）。
    static func decodeHTML(_ data: Data) -> String? {
        guard !data.isEmpty else { return "" }

        // 1. 纯 UTF-8 / ASCII 页面（例如 Cloudflare 质询页、新版接口）
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }

        // 2. GB 系列严格解码
        let candidates = gbCandidates
        for enc in candidates {
            if let text = String(data: data, encoding: enc) {
                return text
            }
        }

        // 3. 字节级修复（个别非法字节不再连累整页）
        if !candidates.isEmpty {
            let repaired = repairGBBytes(data)
            for enc in candidates {
                if let text = String(data: repaired, encoding: enc) {
                    return text
                }
            }
        }

        // 4. 最后兜底：UTF-8 替换模式（总会产出可读的 ASCII 部分）
        return String(decoding: data, as: UTF8.self)
    }

    /// 把原始字节按 GBK / GB18030 的字节结构走一遍，非法字节/非法序列替换成 `?`（0x3F），
    /// 其余原样保留。保证输出是“形式上合法”的 GBK 字节流，可以再交给系统解码。
    static func repairGBBytes(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var i = 0
        let n = bytes.count
        while i < n {
            let b0 = bytes[i]
            if b0 < 0x80 {
                out.append(b0)
                i += 1
                continue
            }
            if b0 >= 0x81 && b0 <= 0xFE, i + 1 < n {
                let b1 = bytes[i + 1]
                if b1 >= 0x30 && b1 <= 0x39 {
                    // GB18030 四字节：81-FE 30-39 81-FE 30-39
                    if i + 3 < n {
                        let b2 = bytes[i + 2]
                        let b3 = bytes[i + 3]
                        if b2 >= 0x81 && b2 <= 0xFE && b3 >= 0x30 && b3 <= 0x39 {
                            out.append(b0); out.append(b1); out.append(b2); out.append(b3)
                            i += 4
                            continue
                        }
                    }
                } else if b1 >= 0x40 && b1 <= 0xFE && b1 != 0x7F {
                    // GBK 两字节：81-FE 40-FE（不含 7F）
                    out.append(b0); out.append(b1)
                    i += 2
                    continue
                }
            }
            // 非法字节或残缺序列
            out.append(0x3F)
            i += 1
        }
        return Data(out)
    }
}