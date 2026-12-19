import Foundation

/// An Obsidian vault as Noot uses it: where unique notes go, how they are named, which template
/// starts them and where attachments land. Everything defaults to what the vault's own
/// `.obsidian` settings say, so Noot and Obsidian create the same notes.
struct ObsidianVault: Sendable, Equatable {
    /// Choices the user made in Noot, which win over the vault's settings. All optional.
    struct Overrides: Sendable, Equatable, Codable {
        /// Vault-relative folder for new notes.
        var noteFolder: String?
        /// Moment.js format for new note names.
        var nameFormat: String?
        /// Vault-relative template path; an empty string means "no template".
        var templatePath: String?
        /// Vault-relative attachments folder.
        var attachmentFolder: String?

        init(noteFolder: String? = nil, nameFormat: String? = nil,
             templatePath: String? = nil, attachmentFolder: String? = nil) {
            self.noteFolder = noteFolder
            self.nameFormat = nameFormat
            self.templatePath = templatePath
            self.attachmentFolder = attachmentFolder
        }
    }

    /// What `.obsidian/*.json` says, read fresh whenever a note or attachment is created.
    struct Settings: Sendable, Equatable {
        /// Unique note creator (core plugin `zk-prefixer`).
        var uniqueFolder: String?
        var uniqueFormat: String?
        var uniqueTemplate: String?
        /// Core Templates plugin.
        var templatesFolder: String?
        var templateDateFormat: String?
        var templateTimeFormat: String?
        /// Files & links.
        var attachmentFolderPath: String?
        var useMarkdownLinks = false
        var newLinkFormat = "shortest"
    }

    static let defaultNameFormat = "YYYYMMDDHHmm"
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "bmp", "svg", "webp", "heic", "heif", "tif", "tiff", "avif"]

    let root: URL
    var overrides: Overrides

    init(root: URL, overrides: Overrides = Overrides()) {
        self.root = root.standardizedFileURL
        self.overrides = overrides
    }

    var name: String { root.lastPathComponent }
    var configDirectory: URL { root.appendingPathComponent(".obsidian", isDirectory: true) }
    var looksLikeVault: Bool { FileManager.default.fileExists(atPath: configDirectory.path) }

    // MARK: - Settings

    func readSettings() -> Settings {
        var settings = Settings()
        if let zk = json("zk-prefixer.json") {
            settings.uniqueFolder = zk["folder"] as? String
            settings.uniqueFormat = zk["format"] as? String
            settings.uniqueTemplate = zk["template"] as? String
        }
        if let templates = json("templates.json") {
            settings.templatesFolder = templates["folder"] as? String
            settings.templateDateFormat = templates["dateFormat"] as? String
            settings.templateTimeFormat = templates["timeFormat"] as? String
        }
        if let app = json("app.json") {
            settings.attachmentFolderPath = app["attachmentFolderPath"] as? String
            settings.useMarkdownLinks = app["useMarkdownLinks"] as? Bool ?? false
            settings.newLinkFormat = app["newLinkFormat"] as? String ?? "shortest"
        }
        return settings
    }

    private func json(_ file: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: configDirectory.appendingPathComponent(file)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: - Resolution

    func noteFolderPath(_ settings: Settings) -> String {
        Self.clean(overrides.noteFolder ?? settings.uniqueFolder ?? "")
    }

    func noteFolder(_ settings: Settings) -> URL { url(forVaultPath: noteFolderPath(settings), directory: true) }

    func nameFormat(_ settings: Settings) -> String {
        let format = overrides.nameFormat ?? settings.uniqueFormat ?? ""
        return format.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultNameFormat : format
    }

    /// The template file, or nil for none. Obsidian stores the path with or without `.md`.
    func templateURL(_ settings: Settings) -> URL? {
        let raw = Self.clean(overrides.templatePath ?? settings.uniqueTemplate ?? "")
        guard !raw.isEmpty else { return nil }
        var candidates = [raw, raw + ".md"]
        if let folder = settings.templatesFolder.map(Self.clean), !folder.isEmpty, !raw.hasPrefix(folder + "/") {
            candidates += [folder + "/" + raw, folder + "/" + raw + ".md"]
        }
        return candidates.lazy.map { url(forVaultPath: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Obsidian's "Default location for new attachments": `/` is the vault root,
    /// `./` the note's own folder, `./sub` a folder under it, anything else vault-relative.
    func attachmentFolder(_ settings: Settings, forNoteIn noteFolder: URL) -> URL {
        if let custom = overrides.attachmentFolder { return url(forVaultPath: Self.clean(custom), directory: true) }
        let raw = (settings.attachmentFolderPath ?? "/").trimmingCharacters(in: .whitespaces)
        if raw == "/" || raw.isEmpty { return root }
        if raw == "./" || raw == "." { return noteFolder }
        if raw.hasPrefix("./") {
            return noteFolder.appendingPathComponent(Self.clean(String(raw.dropFirst(2))), isDirectory: true)
        }
        return url(forVaultPath: Self.clean(raw), directory: true)
    }

    func url(forVaultPath path: String, directory: Bool = false) -> URL {
        let clean = Self.clean(path)
        return clean.isEmpty ? root : root.appendingPathComponent(clean, isDirectory: directory)
    }

    /// The vault-relative path of a file inside the vault, or nil for one outside it.
    func vaultPath(of url: URL) -> String? {
        let base = root.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(base + "/") else { return nil }
        return String(path.dropFirst(base.count + 1))
    }

    static func clean(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true)
            .filter { $0 != "." }
            .joined(separator: "/")
    }

    // MARK: - New notes

    /// A new unique note: its name from the format, its body from the template.
    func newNote(at date: Date = Date(), calendar: Calendar = .current) -> NewNote {
        let settings = readSettings()
        // The name the file will really get (`… 2` in a busy minute), so `{{title}}` and
        // `tp.file.title` in the template say what the file is called.
        let title = Self.freeTitle(
            Self.safeFileName(MomentFormat.string(from: date, format: nameFormat(settings), calendar: calendar)),
            in: noteFolder(settings))
        guard let template = templateURL(settings),
              let source = try? String(contentsOf: template, encoding: .utf8)
        else { return NewNote(title: title, source: "", caret: nil) }
        let rendered = ObsidianTemplate.render(
            source, title: title, date: date, calendar: calendar,
            dateFormat: settings.templateDateFormat, timeFormat: settings.templateTimeFormat,
            folder: noteFolderPath(settings))
        return NewNote(title: title, source: rendered.text, caret: rendered.caret)
    }

    /// The first of `base`, `base 2`, `base 3`… with no note in `folder`, as the repository picks.
    static func freeTitle(_ base: String, in folder: URL) -> String {
        var suffix = 1
        while true {
            let title = NotesRepository.candidateTitle(base: base, suffix: suffix)
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent(title + ".md").path) {
                return title
            }
            suffix += 1
        }
    }

    /// Obsidian refuses these in file names; `/` would also make a folder.
    static func safeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\0")
        let cleaned = raw.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.hasPrefix(".") ? String(cleaned.drop { $0 == "." }) : cleaned
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    // MARK: - Attachments

    /// Obsidian's name for pasted image data, e.g. `Pasted image 20261219074512.png`.
    static func pastedImageName(at date: Date = Date(), ext: String = "png", calendar: Calendar = .current) -> String {
        "Pasted image \(MomentFormat.string(from: date, format: "YYYYMMDDHHmmss", calendar: calendar)).\(ext)"
    }

    /// `name.ext`, then `name 1.ext`, `name 2.ext`… — the first that is free in `folder`.
    static func availableURL(for fileName: String, in folder: URL) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = folder.appendingPathComponent(fileName)
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = "\(base) \(suffix)" + (ext.isEmpty ? "" : ".\(ext)")
            candidate = folder.appendingPathComponent(name)
            suffix += 1
        }
        return candidate
    }

    /// The embed Obsidian itself would write for an attachment saved at `file`.
    func embed(for file: URL, fromNoteIn noteFolder: URL, settings: Settings) -> String {
        let vaultRelative = vaultPath(of: file) ?? file.lastPathComponent
        let target: String
        switch settings.newLinkFormat {
        case "absolute":
            target = vaultRelative
        case "relative":
            target = Self.relativePath(from: vaultPath(of: noteFolder) ?? "", to: vaultRelative)
        default:
            target = file.lastPathComponent
        }
        if settings.useMarkdownLinks {
            let encoded = target.addingPercentEncoding(withAllowedCharacters: Self.markdownPathAllowed) ?? target
            return "![](\(encoded))"
        }
        return "![[\(target)]]"
    }

    private static let markdownPathAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "()")
        return set
    }()

    static func relativePath(from folder: String, to file: String) -> String {
        let from = folder.split(separator: "/").map(String.init)
        let to = file.split(separator: "/").map(String.init)
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let ups = Array(repeating: "..", count: from.count - common)
        return (ups + to[common...]).joined(separator: "/")
    }

    // MARK: - Embeds

    /// Where an embed's target lives, looked up the way Obsidian does for the common cases:
    /// an exact path, the note's folder, the attachments folder, then anywhere by file name.
    func resolve(_ target: String, fromNoteIn noteFolder: URL, settings: Settings, index: VaultFileIndex?) -> URL? {
        let decoded = target.removingPercentEncoding ?? target
        let candidates = [
            noteFolder.appendingPathComponent(decoded),
            url(forVaultPath: decoded),
            attachmentFolder(settings, forNoteIn: noteFolder).appendingPathComponent(decoded),
        ]
        if let hit = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            return hit.standardizedFileURL
        }
        return index?.lookup((decoded as NSString).lastPathComponent)
    }
}

/// What `create` writes for a new note, and where its caret starts.
struct NewNote: Sendable, Equatable {
    let title: String
    let source: String
    /// UTF-16 offset for the caret; nil means the end of the note.
    let caret: Int?
}

/// File names to URLs across the vault, for `![[name.png]]` embeds that do not say where.
/// Built once in the background and rebuilt on a miss, at most every few seconds.
final class VaultFileIndex: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var byName: [String: URL] = [:]
    private var builtAt: Date?
    private var building = false
    var onRebuilt: (@Sendable () -> Void)?

    init(root: URL) { self.root = root }

    func lookup(_ fileName: String) -> URL? {
        lock.lock()
        let hit = byName[fileName.lowercased()]
        let stale = builtAt.map { Date().timeIntervalSince($0) > 5 } ?? true
        lock.unlock()
        if hit == nil, stale { rebuild() }
        return hit
    }

    func rebuild() {
        lock.lock()
        guard !building else { lock.unlock(); return }
        building = true
        lock.unlock()
        let root = root
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let names = Self.scan(root)
            guard let self else { return }
            self.lock.lock()
            self.byName = names
            self.builtAt = Date()
            self.building = false
            self.lock.unlock()
            self.onRebuilt?()
        }
    }

    static func scan(_ root: URL) -> [String: URL] {
        var names: [String: URL] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return names }
        for case let url as URL in walker {
            guard url.pathExtension.lowercased() != "md",
                  (try? url.resourceValues(forKeys: Set(keys)).isRegularFile) == true else { continue }
            let key = url.lastPathComponent.lowercased()
            if names[key] == nil { names[key] = url.standardizedFileURL }
        }
        return names
    }
}
