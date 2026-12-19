import Foundation

/// What the vault already holds, for suggestions while editing Properties: note names for
/// links, tags, and the values other notes give each property — Obsidian's metadata cache, in small.
struct VaultCatalog: Sendable, Equatable {
    struct Note: Sendable, Equatable, Hashable {
        /// The name a link uses: the file name without `.md`.
        let name: String
        /// Vault-relative path, for telling two notes with one name apart.
        let path: String
        let modifiedAt: Date
    }

    private(set) var notes: [Note] = []
    /// Tag → how many notes use it.
    private(set) var tags: [String: Int] = [:]
    /// Property key → value → how many notes use it, for keys with text or list values.
    private(set) var values: [String: [String: Int]] = [:]

    // MARK: - Building

    /// Reads every note in the vault. Slow for a big vault: run it off the main thread.
    static func scan(_ root: URL) -> VaultCatalog {
        var catalog = VaultCatalog()
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return catalog }
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let source = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            let path = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : url.lastPathComponent
            catalog.add(
                Note(name: url.deletingPathExtension().lastPathComponent, path: path,
                     modifiedAt: values.contentModificationDate ?? .distantPast),
                source: source)
        }
        catalog.notes.sort { $0.modifiedAt > $1.modifiedAt }
        return catalog
    }

    mutating func add(_ note: Note, source: String) {
        notes.append(note)
        var noteTags = Set<String>()
        let located = Frontmatter.locate(in: source)
        if let frontmatter = located?.frontmatter {
            for property in frontmatter.properties {
                let items: [String]
                switch property.value {
                case .text(let text): items = [text]
                case .list(let list): items = list
                default: items = []
                }
                let lower = property.key.lowercased()
                if lower == "tags" || lower == "tag" {
                    for item in items {
                        // `tags: a, b` and `tags: a b` both occur in the wild.
                        for tag in item.split(whereSeparator: { $0 == "," || $0 == " " }) {
                            let normalized = PropertyTag.normalized(String(tag))
                            if !normalized.isEmpty { noteTags.insert(normalized) }
                        }
                    }
                } else {
                    for item in Set(items) where !item.isEmpty && item.count <= 200 {
                        values[property.key, default: [:]][item, default: 0] += 1
                    }
                }
            }
        }
        let body = located.map { (source as NSString).substring(from: NSMaxRange($0.range)) } ?? source
        noteTags.formUnion(Self.inlineTags(in: body))
        for tag in noteTags { tags[tag, default: 0] += 1 }
    }

    private static let inlineTag = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_/&#\]\)`])#([\p{L}\p{N}_/-]*[\p{L}_/-][\p{L}\p{N}_/-]*)"#)

    /// `#tag` and `#nested/tag` in the text, outside code; a bare number like `#1` is not a tag.
    static func inlineTags(in body: String) -> Set<String> {
        var found = Set<String>()
        var inFence = false
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            guard !inFence, line.contains("#") else { continue }
            // Drop inline code spans before looking.
            let text = line.replacingOccurrences(of: "`[^`]*`", with: "", options: .regularExpression) as NSString
            for match in inlineTag.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                let tag = text.substring(with: match.range(at: 1))
                if !tag.hasSuffix("/") { found.insert(tag) }
            }
        }
        return found
    }

    // MARK: - Suggestions

    /// Notes for a link, best match first; recent notes first when the query is empty.
    func suggestNotes(_ query: String, limit: Int = 8) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return Array(notes.prefix(limit)) }
        return notes.compactMap { note -> (Note, Int)? in
            if let match = FuzzyMatch.match(query: trimmed, candidate: note.name) { return (note, match.score + 50) }
            return FuzzyMatch.match(query: trimmed, candidate: note.path).map { (note, $0.score) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.modifiedAt > $1.0.modifiedAt }
        .prefix(limit).map(\.0)
    }

    func suggestTags(_ query: String, excluding: [String] = [], limit: Int = 8) -> [String] {
        let skip = Set(excluding.map { $0.lowercased() })
        return Self.rank(tags, query: PropertyTag.normalized(query), limit: limit) { !skip.contains($0.lowercased()) }
    }

    /// Values other notes give this key, e.g. every `status` in use.
    func suggestValues(for key: String, query: String, excluding: [String] = [], limit: Int = 8) -> [String] {
        let skip = Set(excluding)
        return Self.rank(values[key] ?? [:], query: query, limit: limit) { !skip.contains($0) }
    }

    /// How a property is usually filled across the vault. The panel decides its suggestions from
    /// this and the property's type, never from the key's name, so a property a future template
    /// adds behaves well without any code change.
    struct ValueProfile: Equatable, Sendable {
        /// More than half the values are `[[links]]`: suggest notes as soon as typing starts.
        let mostlyLinks: Bool
        /// A small set of values that keep coming back: offer them on focus, before typing.
        let isVocabulary: Bool
    }

    func profile(for key: String) -> ValueProfile {
        let counts = values[key] ?? [:]
        let uses = counts.values.reduce(0, +)
        guard uses > 0 else { return ValueProfile(mostlyLinks: false, isVocabulary: false) }
        let linkUses = counts.filter { PropertyLink($0.key) != nil }.values.reduce(0, +)
        let distinct = counts.count
        return ValueProfile(
            mostlyLinks: linkUses * 2 > uses,
            isVocabulary: uses >= 3 && distinct <= 20 && uses >= distinct * 2)
    }

    private static func rank(
        _ counts: [String: Int], query: String, limit: Int, include: (String) -> Bool
    ) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return counts.compactMap { item, count -> (String, Int)? in
            guard include(item) else { return nil }
            guard !trimmed.isEmpty else { return (item, count) }
            return FuzzyMatch.match(query: trimmed, candidate: item).map { (item, $0.score * 1_000 + count) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        .prefix(limit).map(\.0)
    }

    /// The note a link points at: an exact path, else the newest note with that name.
    func note(for link: PropertyLink) -> Note? {
        let target = link.target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? link.target
        let lower = target.lowercased()
        return notes.first { $0.path.lowercased() == lower || $0.path.lowercased() == lower + ".md" }
            ?? notes.first { $0.name.lowercased() == lower }
    }
}
