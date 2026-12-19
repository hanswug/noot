import Foundation

/// The type Obsidian gives a property, which decides how it is shown and edited.
/// Noot only reads types: they are set in Obsidian (`.obsidian/types.json`), never here.
enum PropertyType: String, Sendable, Equatable, CaseIterable {
    case text
    case multitext
    case number
    case checkbox
    case date
    case datetime
    case tags
    case aliases

    var isList: Bool { self == .multitext || self == .tags || self == .aliases }

    /// SF Symbol shown beside the key, as Obsidian shows an icon per type.
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .multitext: return "list.bullet"
        case .number: return "number"
        case .checkbox: return "checkmark.square"
        case .date: return "calendar"
        case .datetime: return "clock"
        case .tags: return "tag"
        case .aliases: return "arrowshape.turn.up.right"
        }
    }

    /// Obsidian's names for the types, for the icon's tooltip.
    var title: String {
        switch self {
        case .text: return "Text"
        case .multitext: return "List"
        case .number: return "Number"
        case .checkbox: return "Checkbox"
        case .date: return "Date"
        case .datetime: return "Date & time"
        case .tags: return "Tags"
        case .aliases: return "Aliases"
        }
    }

    /// The empty value a new property of this type starts with.
    var emptyValue: Frontmatter.Value {
        switch self {
        case .checkbox: return .bool(false)
        case .multitext, .tags, .aliases: return .list([])
        default: return .empty
        }
    }
}

/// Property types for a vault: `.obsidian/types.json`, Obsidian's built-ins, then a guess
/// from the value — the same order Obsidian uses.
struct PropertyTypes: Sendable, Equatable {
    let assigned: [String: PropertyType]

    static let builtIn: [String: PropertyType] = [
        "tags": .tags, "aliases": .aliases, "cssclasses": .multitext,
    ]

    init(assigned: [String: PropertyType] = [:]) {
        self.assigned = assigned
    }

    /// Reads `{"types": {"relationships": "multitext", …}}`.
    static func load(from vault: ObsidianVault) -> PropertyTypes {
        let url = vault.configDirectory.appendingPathComponent("types.json")
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let types = json["types"] as? [String: String]
        else { return PropertyTypes() }
        return PropertyTypes(assigned: types.compactMapValues(PropertyType.init(rawValue:)))
    }

    func type(of key: String, value: Frontmatter.Value?) -> PropertyType {
        if let type = assigned[key] ?? assigned[key.lowercased()] ?? Self.builtIn[key.lowercased()] { return type }
        switch value {
        case .list: return .multitext
        case .bool: return .checkbox
        case .text(let text):
            if Self.isDateTime(text) { return .datetime }
            if Self.isDate(text) { return .date }
            if Double(text) != nil { return .number }
            return .text
        default: return .text
        }
    }

    static func isDate(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    static func isDateTime(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil
    }
}
