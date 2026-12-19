import Foundation

/// An image embed that fills its whole line — `![[photo.png]]`, `![[photo.png|300]]` or
/// `![alt](photo.png)` — which the editor draws as the picture itself.
struct NoteEmbed: Sendable, Equatable, Hashable {
    let target: String
    /// From `|300` or `|300x200`; Obsidian's way to size an embed.
    let width: Int?
    let height: Int?

    var isImage: Bool {
        let ext = (target as NSString).pathExtension.lowercased()
        return ObsidianVault.imageExtensions.contains(ext)
    }

    /// Nil unless the line holds one embed and nothing else but whitespace.
    static func parse(line: String) -> NoteEmbed? {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("![["), text.hasSuffix("]]"), text.count > 5 {
            let inner = text.dropFirst(3).dropLast(2)
            guard !inner.contains("[["), !inner.contains("]]") else { return nil }
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            var target = String(parts[0]).trimmingCharacters(in: .whitespaces)
            // `![[photo.png#section]]` style suffixes never name a different file.
            if let hash = target.firstIndex(of: "#") { target = String(target[..<hash]) }
            let size = parts.count > 1 ? Self.size(String(parts[1])) : (nil, nil)
            return make(target, size)
        }
        if text.hasPrefix("!["), text.hasSuffix(")"),
           let middle = text.range(of: "](") {
            let alt = text[text.index(text.startIndex, offsetBy: 2)..<middle.lowerBound]
            guard !alt.contains("]") else { return nil }
            var target = String(text[middle.upperBound..<text.index(before: text.endIndex)])
                .trimmingCharacters(in: .whitespaces)
            if target.hasPrefix("<"), target.hasSuffix(">") { target = String(target.dropFirst().dropLast()) }
            // A title (`"…"`) after the path is allowed by Markdown.
            if let space = target.range(of: " \"") { target = String(target[..<space.lowerBound]) }
            let altParts = alt.split(separator: "|", maxSplits: 1)
            let size = altParts.count > 1 ? Self.size(String(altParts[1])) : (nil, nil)
            return make(target.removingPercentEncoding ?? target, size)
        }
        return nil
    }

    private static func make(_ target: String, _ size: (Int?, Int?)) -> NoteEmbed? {
        guard !target.isEmpty, !target.contains("://") else { return nil }
        let embed = NoteEmbed(target: target, width: size.0, height: size.1)
        return embed.isImage ? embed : nil
    }

    private static func size(_ text: String) -> (Int?, Int?) {
        let parts = text.trimmingCharacters(in: .whitespaces).lowercased().split(separator: "x")
        guard let first = parts.first, let width = Int(first), width > 0 else { return (nil, nil) }
        let height = parts.count > 1 ? Int(parts[1]) : nil
        return (width, height)
    }
}

/// The YAML block at the very top of a note (`---` … `---`), which Obsidian shows as Properties.
enum NoteFrontmatter {
    /// Line indexes (0-based) of the opening and closing `---`, given each line's text.
    static func range(lines: [String]) -> ClosedRange<Int>? {
        guard let first = lines.first, isDelimiter(first) else { return nil }
        for index in lines.indices.dropFirst() {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line == "---" || line == "..." { return 0...index }
        }
        return nil
    }

    static func isDelimiter(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == "---"
    }

    /// UTF-16 length of the leading block, closing line and its newline included; nil without
    /// one. Matches `NoteMarkdownParser`, so it ends exactly where the hidden lines do.
    static func blockLength(in text: NSString) -> Int? {
        var location = 0
        var index = 0
        while location < text.length {
            var lineEnd = 0, contentsEnd = 0
            text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let line = text.substring(with: NSRange(location: location, length: contentsEnd - location))
            if index == 0 {
                guard isDelimiter(line) else { return nil }
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "..." { return lineEnd }
            }
            location = lineEnd
            index += 1
        }
        return nil
    }

    /// The source with a leading frontmatter block removed, for titles and previews.
    static func strip(_ source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        guard let range = range(lines: lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }) else {
            return source
        }
        return lines.dropFirst(range.upperBound + 1).joined(separator: "\n")
    }
}
