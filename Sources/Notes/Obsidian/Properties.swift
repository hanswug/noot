import Foundation

/// A note's Properties (its YAML frontmatter) as Obsidian edits them: an ordered list of
/// keys with text, list or checkbox values. Edits rewrite only the properties that changed;
/// everything Noot does not understand — nested maps, block scalars, comments — is kept
/// byte for byte, so editing a tag never reformats the rest of the block.
struct Frontmatter: Equatable, Sendable {
    enum Value: Equatable, Sendable {
        case empty
        case text(String)
        case list([String])
        case bool(Bool)
        /// YAML Noot leaves alone: a nested map, a `|` or `>` block, anything unparsed.
        case raw
    }

    struct Property: Equatable, Sendable {
        var key: String
        var value: Value
        /// The lines this property was read from, kept until it is edited.
        fileprivate(set) var lines: [String]?

        init(key: String, value: Value) {
            self.key = key
            self.value = value
            lines = nil
        }

        fileprivate init(key: String, value: Value, lines: [String]) {
            self.key = key
            self.value = value
            self.lines = lines
        }

        var isEditable: Bool { value != .raw }
    }

    private(set) var properties: [Property]
    /// Comments or blank lines before the first key, kept as they were.
    private var leadingLines: [String]

    init(properties: [Property] = []) {
        self.properties = properties
        leadingLines = []
    }

    subscript(key: String) -> Value? {
        properties.first { $0.key == key }?.value
    }

    // MARK: - Reading

    /// Where the block sits in `source` (UTF-16, closing line and its newline included).
    struct Located: Equatable, Sendable {
        let frontmatter: Frontmatter
        let range: NSRange
    }

    /// The note's frontmatter, or nil when it has none.
    static func locate(in source: String) -> Located? {
        let text = source as NSString
        var lines: [String] = []
        var location = 0
        var closingEnd: Int?
        var lineIndex = 0
        while location < text.length {
            var lineEnd = 0, contentsEnd = 0
            text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let line = text.substring(with: NSRange(location: location, length: contentsEnd - location))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if lineIndex == 0 {
                guard trimmed == "---" else { return nil }
            } else if trimmed == "---" || trimmed == "..." {
                closingEnd = lineEnd
                break
            } else {
                lines.append(line)
            }
            location = lineEnd
            lineIndex += 1
        }
        guard let closingEnd else { return nil }
        return Located(frontmatter: parse(lines: lines), range: NSRange(location: 0, length: closingEnd))
    }

    static func parse(lines: [String]) -> Frontmatter {
        var result = Frontmatter()
        var current: (key: String, inline: String, lines: [String], children: [String])?

        func finish() {
            guard let entry = current else { return }
            result.properties.append(Property(
                key: entry.key, value: value(inline: entry.inline, children: entry.children), lines: entry.lines))
            current = nil
        }

        for line in lines {
            if let (key, inline) = keyLine(line) {
                finish()
                current = (key, inline, [line], [])
            } else if current != nil {
                current!.lines.append(line)
                current!.children.append(line)
            } else {
                result.leadingLines.append(line)
            }
        }
        finish()
        return result
    }

    /// `key: value` at the start of a line; a list item or indented line is never a key.
    private static func keyLine(_ line: String) -> (String, String)? {
        guard let first = line.first, !first.isWhitespace, first != "-", first != "#" else { return nil }
        if first == "\"" || first == "'" {
            guard let close = line.dropFirst().firstIndex(of: first) else { return nil }
            let after = line[line.index(after: close)...]
            guard after.hasPrefix(":") else { return nil }
            let key = String(line[line.index(after: line.startIndex)..<close])
            return (key, after.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        // The key ends at the first `:` followed by a space or the end of the line.
        var index = line.startIndex
        while let colon = line[index...].firstIndex(of: ":") {
            let next = line.index(after: colon)
            if next == line.endIndex || line[next] == " " || line[next] == "\t" {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                return (key, line[next...].trimmingCharacters(in: .whitespaces))
            }
            index = next
        }
        return nil
    }

    private static func value(inline: String, children: [String]) -> Value {
        let meaningful = children.filter {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
        if inline.isEmpty {
            guard !meaningful.isEmpty else { return .empty }
            var items: [String] = []
            for child in meaningful {
                let trimmed = child.trimmingCharacters(in: .whitespaces)
                guard trimmed == "-" || trimmed.hasPrefix("- ") else { return .raw }
                let item = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                guard !item.hasPrefix("- "), !item.contains(": ") || isQuoted(item) else { return .raw }
                items.append(scalar(item) ?? "")
            }
            return .list(items.filter { !$0.isEmpty })
        }
        guard meaningful.isEmpty else { return .raw }
        let stripped = stripComment(inline)
        if stripped.hasPrefix("|") || stripped.hasPrefix(">") || stripped.hasPrefix("{")
            || stripped.hasPrefix("&") || stripped.hasPrefix("*") || stripped.hasPrefix("!") {
            return .raw
        }
        if stripped.hasPrefix("[") {
            guard stripped.hasSuffix("]") else {
                // `[[Note]]` unquoted is a nested flow list in YAML, but Obsidian users write it.
                return .raw
            }
            if stripped.hasPrefix("[["), stripped.hasSuffix("]]"), !stripped.dropFirst(2).dropLast(2).contains("]") {
                return .text(stripped)
            }
            guard let items = flowList(String(stripped.dropFirst().dropLast())) else { return .raw }
            return .list(items)
        }
        switch stripped.lowercased() {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null", "~", "": return .empty
        default: break
        }
        guard let text = scalar(stripped) else { return .raw }
        return .text(text)
    }

    private static func isQuoted(_ text: String) -> Bool {
        text.count >= 2 && ((text.hasPrefix("\"") && text.hasSuffix("\"")) || (text.hasPrefix("'") && text.hasSuffix("'")))
    }

    /// A plain or quoted YAML scalar; nil for one that is malformed.
    static func scalar(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("\"") {
            guard text.count >= 2, text.hasSuffix("\""), !text.hasSuffix("\\\"") || text.hasSuffix("\\\\\"") else {
                return nil
            }
            var output = ""
            var escaping = false
            for character in text.dropFirst().dropLast() {
                if escaping {
                    switch character {
                    case "n": output.append("\n")
                    case "t": output.append("\t")
                    default: output.append(character)
                    }
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else {
                    output.append(character)
                }
            }
            return output
        }
        if text.hasPrefix("'") {
            guard text.count >= 2, text.hasSuffix("'") else { return nil }
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return stripComment(text)
    }

    /// A trailing ` # comment` is not part of a plain value.
    private static func stripComment(_ text: String) -> String {
        guard !isQuoted(text), let range = text.range(of: " #") else { return text }
        return text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
    }

    /// `a, "b, c", 'd'` split on commas outside quotes and brackets.
    private static func flowList(_ inner: String) -> [String]? {
        var items: [String] = []
        var current = ""
        var quote: Character?
        var depth = 0
        for character in inner {
            if let open = quote {
                current.append(character)
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == "[" {
                depth += 1
                current.append(character)
            } else if character == "]" {
                depth -= 1
                current.append(character)
            } else if character == ",", depth == 0 {
                items.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        guard quote == nil else { return nil }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty || !items.isEmpty { items.append(current) }
        var values: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let value = scalar(trimmed) else { return nil }
            values.append(value)
        }
        return values
    }

    // MARK: - Editing

    /// Sets a property, adding it at the end when it is new. A raw property is never replaced.
    mutating func set(_ key: String, to value: Value) {
        guard value != .raw else { return }
        if let index = properties.firstIndex(where: { $0.key == key }) {
            guard properties[index].isEditable, properties[index].value != value else { return }
            properties[index].value = value
            properties[index].lines = nil
        } else {
            properties.append(Property(key: key, value: value))
        }
    }

    mutating func remove(_ key: String) {
        properties.removeAll { $0.key == key }
    }

    /// Renames a key in place; refused when the new name is taken or empty.
    @discardableResult
    mutating func rename(_ key: String, to newKey: String) -> Bool {
        let newKey = newKey.trimmingCharacters(in: .whitespaces)
        guard !newKey.isEmpty, !properties.contains(where: { $0.key == newKey }),
              let index = properties.firstIndex(where: { $0.key == key }), properties[index].isEditable
        else { return false }
        properties[index].key = newKey
        properties[index].lines = nil
        return true
    }

    mutating func move(_ key: String, to position: Int) {
        guard let index = properties.firstIndex(where: { $0.key == key }) else { return }
        let property = properties.remove(at: index)
        properties.insert(property, at: max(0, min(position, properties.count)))
    }

    // MARK: - Writing

    /// The whole block, delimiters included, in the style Obsidian writes.
    func serialized() -> String {
        var lines = ["---"] + leadingLines
        for property in properties {
            lines += property.lines ?? Self.lines(for: property)
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The single replacement that puts this frontmatter into `source`, for one undo step.
    /// No properties and no frontmatter before means no change.
    func edit(for source: String) -> (range: NSRange, replacement: String)? {
        let existing = Self.locate(in: source)
        if properties.isEmpty, leadingLines.isEmpty {
            guard let existing else { return nil }
            return (existing.range, "")
        }
        let replacement = serialized()
        if let existing {
            let current = (source as NSString).substring(with: existing.range)
            // A note that ends right at its closing `---` keeps ending there.
            let fitted = current.hasSuffix("\n") ? replacement : String(replacement.dropLast())
            return current == fitted ? nil : (existing.range, fitted)
        }
        return (NSRange(location: 0, length: 0), replacement)
    }

    private static func lines(for property: Property) -> [String] {
        let key = keyText(property.key)
        switch property.value {
        case .empty, .raw:
            return ["\(key):"]
        case .bool(let flag):
            return ["\(key): \(flag)"]
        case .text(let text):
            return ["\(key): \(quotedIfNeeded(text))"]
        case .list(let items):
            guard !items.isEmpty else { return ["\(key): []"] }
            return ["\(key):"] + items.map { "  - \(quotedIfNeeded($0))" }
        }
    }

    private static func keyText(_ key: String) -> String {
        let plain = !key.contains(":") && !key.contains("#") && key.first.map { !"\"'-[{&*!|>%@`".contains($0) } ?? false
        return plain && key == key.trimmingCharacters(in: .whitespaces) ? key : "\"\(escaped(key))\""
    }

    /// Plain when YAML would read it back unchanged as text; double-quoted otherwise.
    static func quotedIfNeeded(_ text: String) -> String {
        guard !text.isEmpty else { return "\"\"" }
        let indicators = "-?:,[]{}#&*!|>'\"%@`"
        let lower = text.lowercased()
        let needsQuotes =
            indicators.contains(text.first!)
            || text != text.trimmingCharacters(in: .whitespaces)
            || text.contains(": ") || text.contains(" #") || text.hasSuffix(":")
            || text.contains("\n") || text.contains("\t")
            || ["true", "false", "null", "~", "yes", "no", "on", "off"].contains(lower)
        return needsQuotes ? "\"\(escaped(text))\"" : text
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}

// MARK: - Links and tags in values

/// `[[Note]]`, `[[Note|Alias]]` or `[[Note#Heading]]` as a property value.
struct PropertyLink: Equatable, Sendable {
    let target: String
    let alias: String?

    var displayName: String { alias ?? (target as NSString).lastPathComponent }

    init?(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("[["), text.hasSuffix("]]"), text.count > 4 else { return nil }
        let inner = text.dropFirst(2).dropLast(2)
        guard !inner.contains("[["), !inner.contains("]]") else { return nil }
        let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let target = parts[0].trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        self.target = target
        alias = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
    }

    /// The value written for a note picked from suggestions.
    static func value(for noteName: String) -> String { "[[\(noteName)]]" }
}

enum PropertyTag {
    /// A tag as stored in `tags:` — Obsidian keeps them without `#`.
    static func normalized(_ raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespaces)
        while tag.hasPrefix("#") { tag.removeFirst() }
        return tag.replacingOccurrences(of: " ", with: "-")
    }
}
