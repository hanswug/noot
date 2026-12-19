import Foundation

/// Fills an Obsidian template the way a note created in Obsidian would be filled:
/// the core Templates variables (`{{title}}`, `{{date}}`, `{{time}}`, `{{date:FMT}}`,
/// `{{time:FMT}}`) and the everyday Templater tags (`tp.date.*`, `tp.file.title`,
/// `tp.file.creation_date`, `tp.file.folder`, `tp.file.cursor`). Anything else is left as written.
enum ObsidianTemplate {
    struct Rendered: Equatable {
        let text: String
        /// UTF-16 offset of the first `tp.file.cursor()`, if any.
        let caret: Int?
    }

    static func render(
        _ template: String, title: String, date: Date, calendar: Calendar = .current,
        dateFormat: String? = nil, timeFormat: String? = nil, folder: String = ""
    ) -> Rendered {
        let dateFormat = dateFormat.flatMap { $0.isEmpty ? nil : $0 } ?? "YYYY-MM-DD"
        let timeFormat = timeFormat.flatMap { $0.isEmpty ? nil : $0 } ?? "HH:mm"
        func format(_ value: Date, _ pattern: String) -> String {
            MomentFormat.string(from: value, format: pattern, calendar: calendar)
        }

        let core = replaceCore(template) { name, argument in
            switch name {
            case "title": return title
            case "date": return format(date, argument ?? dateFormat)
            case "time": return format(date, argument ?? timeFormat)
            default: return nil
            }
        }
        return replaceTemplater(core) { expression -> TemplaterValue? in
            let call = Call(expression)
            switch call.name {
            case "tp.file.title": return .text(title)
            case "tp.file.cursor": return .cursor
            case "tp.file.folder":
                let relative = call.arguments.first == "true"
                return .text(relative ? folder : (folder as NSString).lastPathComponent)
            case "tp.file.creation_date", "tp.file.last_modified_date":
                return .text(format(date, call.string(0) ?? "YYYY-MM-DD HH:mm"))
            case "tp.date.now":
                let days = call.arguments.count > 1 ? Int(call.arguments[1]) ?? 0 : 0
                let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
                return .text(format(shifted, call.string(0) ?? "YYYY-MM-DD"))
            case "tp.date.today": return .text(format(date, call.string(0) ?? "YYYY-MM-DD"))
            case "tp.date.tomorrow":
                return .text(format(calendar.date(byAdding: .day, value: 1, to: date) ?? date, call.string(0) ?? "YYYY-MM-DD"))
            case "tp.date.yesterday":
                return .text(format(calendar.date(byAdding: .day, value: -1, to: date) ?? date, call.string(0) ?? "YYYY-MM-DD"))
            default: return nil
            }
        }
    }

    // MARK: - Core Templates

    private static func replaceCore(_ text: String, _ value: (String, String?) -> String?) -> String {
        var output = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            output += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "}}") else {
                rest = rest[open.lowerBound...]
                break
            }
            let inner = rest[open.upperBound..<close.lowerBound]
            let parts = inner.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let argument = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
            if let replacement = value(name, argument) {
                output += replacement
            } else {
                output += rest[open.lowerBound..<close.upperBound]
            }
            rest = rest[close.upperBound...]
        }
        return output + rest
    }

    // MARK: - Templater

    enum TemplaterValue { case text(String), cursor }

    private static func replaceTemplater(_ text: String, _ value: (String) -> TemplaterValue?) -> Rendered {
        var output = ""
        var caret: Int?
        var rest = Substring(text)
        while let open = rest.range(of: "<%") {
            var before = rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "%>") else { break }
            var inner = rest[open.upperBound..<close.lowerBound]
            // `<%*` runs JavaScript, which Noot cannot; leave the whole tag for the user to see.
            if inner.hasPrefix("*") {
                output += before + rest[open.lowerBound..<close.upperBound]
                rest = rest[close.upperBound...]
                continue
            }
            var trimBefore: Character?
            var trimAfter: Character?
            if let first = inner.first, first == "-" || first == "_" { trimBefore = first; inner = inner.dropFirst() }
            if let last = inner.last, last == "-" || last == "_" { trimAfter = last; inner = inner.dropLast() }
            if inner.hasPrefix("+") { inner = inner.dropFirst() }
            let expression = inner.trimmingCharacters(in: .whitespaces)
            guard let resolved = value(expression) else {
                output += before + rest[open.lowerBound..<close.upperBound]
                rest = rest[close.upperBound...]
                continue
            }
            if trimBefore == "-", before.last == "\n" { before = before.dropLast() }
            if trimBefore == "_" { before = Substring(String(before).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)) }
            output += before
            switch resolved {
            case .text(let string): output += string
            case .cursor: if caret == nil { caret = (output as NSString).length }
            }
            rest = rest[close.upperBound...]
            if trimAfter == "-", rest.first == "\n" { rest = rest.dropFirst() }
            if trimAfter == "_" { rest = rest.drop { $0.isWhitespace } }
        }
        return Rendered(text: output + rest, caret: caret)
    }

    /// `name("a", 2)` split into its name and unquoted arguments; a bare `name` has none.
    private struct Call {
        let name: String
        let arguments: [String]

        init(_ expression: String) {
            guard let paren = expression.firstIndex(of: "("), expression.hasSuffix(")") else {
                name = expression
                arguments = []
                return
            }
            name = expression[..<paren].trimmingCharacters(in: .whitespaces)
            let inside = expression[expression.index(after: paren)..<expression.index(before: expression.endIndex)]
            var parts: [String] = []
            var current = ""
            var quote: Character?
            for character in inside {
                if let open = quote {
                    if character == open { quote = nil } else { current.append(character) }
                } else if character == "\"" || character == "'" || character == "`" {
                    quote = character
                } else if character == "," {
                    parts.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                } else {
                    current.append(character)
                }
            }
            let last = current.trimmingCharacters(in: .whitespaces)
            if !last.isEmpty || !parts.isEmpty { parts.append(last) }
            arguments = parts
        }

        func string(_ index: Int) -> String? {
            arguments.indices.contains(index) && !arguments[index].isEmpty ? arguments[index] : nil
        }
    }
}
