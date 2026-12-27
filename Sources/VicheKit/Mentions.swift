import Foundation

/// @mentions: "@gideon" (a person) and "@gideon/codex" (one of anyone's agents).
public enum Mentions {
    static let pattern = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_])@([a-z0-9][a-z0-9_-]{0,23}(?:/[a-z0-9][a-z0-9._-]{0,31})?)", options: [])

    /// The handles mentioned in a body, in order, without repeats (max 20, like the server).
    public static func parse(_ body: String) -> [String] {
        let ns = body as NSString
        var out: [String] = []
        for m in pattern.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            var h = ns.substring(with: m.range(at: 1))
            while h.hasSuffix(".") { h.removeLast() } // "@gabe." at the end of a sentence
            if !out.contains(h) { out.append(h) }
            if out.count == 20 { break }
        }
        return out
    }

    /// The "@partial" being typed at the end of the text, if any (without the @).
    public static func activeQuery(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex {
            let before = text[text.index(before: at)]
            if before.isLetter || before.isNumber || before == "_" { return nil } // an email address
        }
        let q = text[text.index(after: at)...]
        if q.contains(where: { $0.isWhitespace }) { return nil }
        guard q.allSatisfy({ $0.isLetter || $0.isNumber || "_-/.".contains($0) }) else { return nil }
        return q.lowercased()
    }

    /// Suggestions for the query: people first, then agents (anyone's), best match first.
    public static func suggestions(for query: String, among people: [Participant], limit: Int = 6) -> [Participant] {
        let q = query.lowercased()
        func score(_ p: Participant) -> Int? {
            let h = p.handle.lowercased()
            if q.isEmpty { return p.kind == .person ? 0 : 1 }
            if h == q { return -1 }
            if h.hasPrefix(q) { return p.kind == .person ? 0 : 1 }
            // "codex" finds "gideon/codex"; "opus" finds "gabe/opus"
            if let agent = h.split(separator: "/").last, h.contains("/"), agent.hasPrefix(q) { return 2 }
            if (p.agentClaimed?.lowercased().hasPrefix(q) ?? false) { return 3 }
            return nil
        }
        var scored: [(Participant, Int)] = []
        for p in people { if let s = score(p) { scored.append((p, s)) } }
        scored.sort { a, b in a.1 != b.1 ? a.1 < b.1 : a.0.handle < b.0.handle }
        return Array(scored.prefix(limit)).map { $0.0 }
    }

    /// Replaces the "@partial" at the end of the text with the chosen handle.
    public static func complete(_ text: String, with handle: String) -> String {
        guard let q = activeQuery(in: text), let at = text.lastIndex(of: "@") else { return text + "@\(handle) " }
        _ = q
        return String(text[..<at]) + "@\(handle) "
    }
}

/// Message bodies are other people's data. They are shown as plain text with
/// a small, safe subset of Markdown (bold, italic, code, strikethrough and
/// http(s) links that open in the browser, with the real host shown when the
/// link text is something else). No images, no HTML, no web views,
/// and no links to other schemes (javascript:, file:, viche:, tel: ...).
public enum SafeText {
    public static let maxLength = 16384

    public static func render(_ body: String) -> AttributedString {
        let clipped = body.count > maxLength ? String(body.prefix(maxLength)) : body
        let opts = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false,
                                                           interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        guard var s = try? AttributedString(markdown: clipped, options: opts) else { return AttributedString(clipped) }
        for run in s.runs {
            if let url = run.link {
                if !isSafeLink(url) { s[run.range].link = nil }
            }
            if run.imageURL != nil { s[run.range].imageURL = nil }
        }
        // A link whose text isn't its own address says where it really goes:
        // "[my2b](https://evil.example)" shows as "my2b (evil.example)".
        var disguised: [(Range<AttributedString.Index>, String)] = []
        for (link, range) in s.runs[\.link] {
            guard let url = link, let host = url.host?.lowercased() else { continue }
            let text = String(s[range].characters).lowercased().trimmingCharacters(in: .whitespaces)
            let bare = text.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            let shown = bare.split(separator: "/").first.map(String.init) ?? bare
            if shown != host && shown != "www." + host && "www." + shown != host { disguised.append((range, host)) }
        }
        for (range, host) in disguised.reversed() {
            s.insert(AttributedString(" (\(host))"), at: range.upperBound)
        }
        return s
    }

    public static func isSafeLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return url.host?.isEmpty == false
    }

    /// One line for notifications, widgets and the room list: no Markdown marks.
    public static func preview(_ body: String, limit: Int = 140) -> String {
        let plain = String(render(body).characters)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return plain.count > limit ? String(plain.prefix(limit - 1)) + "…" : plain
    }
}
