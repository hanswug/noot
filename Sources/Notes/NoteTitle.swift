import Foundation

/// A note's title is its filename; one the user has not named yet borrows its first line to show.
enum NoteTitle {
    static let untitled = "Untitled"

    /// Wide enough that the scanned prefix is covered even where every character is four bytes.
    static let headByteCount = 16384

    private static let scanLimit = 4096
    private static let displayLimit = 120

    /// True only for the names `create` claims — `Untitled`, `Untitled 2`, … — never a typed one.
    static func isUnnamed(_ title: String) -> Bool {
        guard title.hasPrefix(untitled) else { return false }
        let suffix = title.dropFirst(untitled.count)
        guard !suffix.isEmpty else { return true }
        let digits = suffix.dropFirst()
        return suffix.hasPrefix(" ") && !digits.isEmpty
            && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The first line carrying visible text, without its Markdown markers and capped to one row.
    static func firstLine(of source: String) -> String? {
        let head = String(source.prefix(scanLimit))
        let text = head as NSString
        let markdown = NoteMarkdownParser.parse(head)
        for (index, line) in markdown.lines.enumerated() {
            // Properties are metadata, never the note's title.
            if let frontmatter = markdown.frontmatter, frontmatter.contains(index) { continue }
            guard !isEmbed(text.substring(with: line.contentRange)) else { continue }
            let title = visibleText(of: line, in: markdown, text: text)
            guard !title.isEmpty else { continue }
            return String(title.prefix(displayLimit))
        }
        return nil
    }

    /// A line that is only a picture or file, `![[scan.pdf]]` or `![](photo.png)`, says nothing.
    private static func isEmbed(_ line: String) -> Bool {
        line.range(of: #"^\s*(!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\))\s*$"#, options: .regularExpression) != nil
    }

    /// The file name a standard note gives itself: its first heading, else its first line, less
    /// what a file name or an Obsidian link cannot hold. Nil while there is nothing to go by.
    static func fileName(for source: String) -> String? {
        let head = String(source.prefix(scanLimit))
        let text = head as NSString
        let markdown = NoteMarkdownParser.parse(head)
        var firstLine: String?
        for (index, line) in markdown.lines.enumerated() {
            if let frontmatter = markdown.frontmatter, frontmatter.contains(index) { continue }
            let isHeading = if case .heading = line.kind { true } else { false }
            guard isHeading || firstLine == nil,
                !isEmbed(text.substring(with: line.contentRange)),
                let name = fileName(fromLine: visibleText(of: line, in: markdown, text: text))
            else { continue }
            if isHeading { return name }
            firstLine = name
        }
        return firstLine
    }

    private static let fileNameLimit = 100

    private static func fileName(fromLine line: String) -> String? {
        let plain = line
            .replacingOccurrences(of: #"\[\[[^\]|]*\|([^\]]*)\]\]"#, with: "$1", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: "[]")).joined()
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|#^").union(.controlCharacters))
            .joined(separator: " ")
        var name = ""
        for word in plain.split(whereSeparator: \.isWhitespace) {
            let next = name.isEmpty ? String(word) : name + " " + word
            // File names are limited in bytes, which emoji and accents use up faster.
            guard next.count <= fileNameLimit, next.utf8.count <= 200 else {
                if name.isEmpty { name = String(word.prefix(40)) }
                break
            }
            name = next
        }
        name = String(name.drop { $0 == "." || $0 == " " })
        return name.isEmpty ? nil : name
    }

    /// A line as it reads when rendered, with the setting on or off: syntax never titles a note.
    private static func visibleText(
        of line: NoteMarkdown.Line, in markdown: NoteMarkdown, text: NSString
    ) -> String {
        switch line.kind {
        case .blank, .rule, .fenceOpen, .fenceClose: return ""
        default: break
        }
        var visible = ""
        var cursor = line.contentRange.location
        let markers = markdown.inlines(of: line).flatMap(\.markerRanges)
        for marker in markers.sorted(by: { $0.location < $1.location }) {
            visible += text.substring(with: NSRange(cursor..<marker.location))
            cursor = NSMaxRange(marker)
        }
        visible += text.substring(with: NSRange(cursor..<NSMaxRange(line.contentRange)))
        return visible.trimmingCharacters(in: .whitespaces)
    }
}
