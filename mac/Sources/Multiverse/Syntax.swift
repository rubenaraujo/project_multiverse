import SwiftUI

/// Small, language-agnostic highlighter for diff lines: comments, strings, numbers and common keywords.
enum Syntax {
    private static let keywords: Set<String> = [
        "func", "function", "def", "class", "struct", "enum", "interface", "type", "import", "from", "export", "package", "return",
        "if", "else", "elif", "for", "while", "switch", "case", "break", "continue", "try", "catch", "except", "finally", "throw", "throws",
        "async", "await", "const", "let", "var", "val", "public", "private", "protected", "static", "final", "new", "this", "self",
        "true", "false", "null", "nil", "None", "True", "False", "in", "is", "not", "and", "or", "with", "as", "extends", "implements",
        "resource", "module", "variable", "output", "data", "local", "locals", "fn", "pub", "use", "mut", "impl", "trait", "match", "where",
    ]
    private static let token = try! NSRegularExpression(
        pattern: #"("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`[^`]*`)|\b(\d[\d_.]*)\b|\b([A-Za-z_][A-Za-z0-9_]*)\b"#)

    private static let hashComment: Set<String> = ["py", "sh", "bash", "zsh", "yml", "yaml", "rb", "toml", "tf", "tfvars", "dockerfile", "mk", "conf", "properties", "r"]
    private static let dashComment: Set<String> = ["sql", "lua", "hs"]

    nonisolated(unsafe) private static var cache: [String: AttributedString] = [:]
    private static let lock = NSLock()

    static let keywordColor = Color(hex: 0xFF7B72)
    static let stringColor = Color(hex: 0xA5D6FF)
    static let numberColor = Color(hex: 0x79C0FF)
    static let commentColor = Color(hex: 0x8B949E)

    static func highlight(_ text: String, path: String) -> AttributedString {
        let ext = (path as NSString).pathExtension.lowercased()
        let name = (path as NSString).lastPathComponent.lowercased()
        let key = "\(ext)|\(text)"
        lock.lock(); let hit = cache[key]; lock.unlock()
        if let hit { return hit }
        var out = AttributedString(text)
        if text.count <= 600 {
            let ns = text as NSString
            let prefix = hashComment.contains(ext) || name == "dockerfile" ? "#" : dashComment.contains(ext) ? "--" : "//"
            let trimmed = text.drop { $0 == " " || $0 == "\t" }
            var codeEnd = ns.length
            var commentRange: NSRange?
            if trimmed.hasPrefix(prefix) || (prefix == "//" && trimmed.hasPrefix("/*")) || (prefix == "//" && trimmed.hasPrefix("*")) {
                commentRange = NSRange(location: 0, length: ns.length); codeEnd = 0
            } else if let r = commentStart(text, prefix: prefix) {
                commentRange = NSRange(location: r, length: ns.length - r); codeEnd = r
            }
            token.enumerateMatches(in: text, range: NSRange(location: 0, length: codeEnd)) { m, _, _ in
                guard let m else { return }
                let color: Color?
                if m.range(at: 1).location != NSNotFound { color = stringColor }
                else if m.range(at: 2).location != NSNotFound { color = numberColor }
                else if keywords.contains(ns.substring(with: m.range(at: 3))) { color = keywordColor }
                else { color = nil }
                if let color { color_(&out, text, m.range, color) }
            }
            if let c = commentRange { color_(&out, text, c, commentColor) }
        }
        lock.lock()
        if cache.count > 20_000 { cache.removeAll() }
        cache[key] = out
        lock.unlock()
        return out
    }

    /// Start of a trailing comment, ignoring comment markers inside quotes.
    private static func commentStart(_ text: String, prefix: String) -> Int? {
        let chars = Array(text.utf16), p = Array(prefix.utf16)
        var quote: UInt16?
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if let q = quote { if c == 92 { i += 1 } else if c == q { quote = nil } }
            else if c == 34 || c == 39 || c == 96 { quote = c }
            else if c == p[0], i + p.count <= chars.count, Array(chars[i..<i + p.count]) == p,
                    i == 0 || chars[i - 1] == 32 || chars[i - 1] == 9 || (prefix == "//" && chars[i - 1] != 58) { return i }
            i += 1
        }
        return nil
    }

    private static func color_(_ s: inout AttributedString, _ text: String, _ r: NSRange, _ color: Color) {
        guard let sr = Range(r, in: text), let lo = AttributedString.Index(sr.lowerBound, within: s), let hi = AttributedString.Index(sr.upperBound, within: s) else { return }
        s[lo..<hi].foregroundColor = color
    }
}
