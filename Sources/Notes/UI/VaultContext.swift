import AppKit
import ImageIO

extension Notification.Name {
    /// Embeds may resolve differently: the vault changed, or its file index finished building.
    static let nootEmbedsChanged = Notification.Name("noot.embedsChanged")
}

/// The editor's view of where notes live: the Obsidian vault and its stream folder, or `~/Noot`.
/// Resolves image embeds for drawing and saves pasted or dropped files as attachments.
@MainActor
final class VaultContext {
    static let shared = VaultContext()

    static let classicDirectory = NootPaths.classicNotesDirectory

    private(set) var vault: ObsidianVault?
    private(set) var notesDirectory: URL = VaultContext.classicDirectory
    private(set) var index: VaultFileIndex?
    /// The text container's width, so an image is sized to the editor it is drawn in.
    var availableWidth: CGFloat = 560

    private var cachedSettings: (value: ObsidianVault.Settings, readAt: Date)?

    /// The vault's notes, tags and property values, for the Properties panel's suggestions.
    private(set) var catalog = VaultCatalog()
    private var catalogScannedAt: Date?
    private var catalogGeneration = 0
    /// Called on the main actor when the catalog changes, so the panel can redraw its links.
    var onCatalogChanged: (() -> Void)?
    private var cachedTypes: (value: PropertyTypes, readAt: Date)?

    private init() {}

    func configure(_ vault: ObsidianVault?) {
        self.vault = vault
        cachedSettings = nil
        if let vault {
            notesDirectory = vault.noteFolder(vault.readSettings())
            let index = VaultFileIndex(root: vault.root)
            index.onRebuilt = {
                Task { @MainActor in NotificationCenter.default.post(name: .nootEmbedsChanged, object: nil) }
            }
            index.rebuild()
            self.index = index
        } else {
            notesDirectory = Self.classicDirectory
            index = nil
        }
        cachedTypes = nil
        catalog = VaultCatalog()
        catalogScannedAt = nil
        catalogGeneration += 1
        onCatalogChanged?()
        scanCatalog()
        NoteImageCache.shared.removeAll()
        NotificationCenter.default.post(name: .nootEmbedsChanged, object: nil)
    }

    /// Obsidian's settings, re-read at most every few seconds so changes made there apply here.
    var settings: ObsidianVault.Settings {
        if let cached = cachedSettings, Date().timeIntervalSince(cached.readAt) < 5 { return cached.value }
        let value = vault?.readSettings() ?? ObsidianVault.Settings()
        cachedSettings = (value, Date())
        return value
    }

    /// The notes folder, with unique and unnamed notes titled by their first line and the rest
    /// by file name. Plain `~/Noot` has no unique notes, and titles everything by first line.
    func makeRepository() -> NotesRepository {
        guard let vault else { return NotesRepository(notesDirectory: notesDirectory) }
        let pattern = ObsidianVault.uniqueNamePattern(format: vault.nameFormat(vault.readSettings()))
        return NotesRepository(notesDirectory: notesDirectory) { title in
            NoteTitle.isUnnamed(title) || title.range(of: pattern, options: .regularExpression) != nil
        }
    }

    // MARK: - Properties

    /// `.obsidian/types.json`, re-read at most every few seconds so a type set in Obsidian applies.
    var propertyTypes: PropertyTypes {
        guard let vault else { return PropertyTypes() }
        if let cached = cachedTypes, Date().timeIntervalSince(cached.readAt) < 5 { return cached.value }
        let value = PropertyTypes.load(from: vault)
        cachedTypes = (value, Date())
        return value
    }

    /// Reads every note in the background; a vault change while it runs drops the result.
    func scanCatalog() {
        guard let root = vault?.root else { return }
        catalogGeneration += 1
        let generation = catalogGeneration
        catalogScannedAt = Date()
        Task.detached(priority: .utility) {
            let scanned = VaultCatalog.scan(root)
            await MainActor.run {
                let context = VaultContext.shared
                guard context.catalogGeneration == generation else { return }
                context.catalog = scanned
                context.onCatalogChanged?()
            }
        }
    }

    /// When the panel opens: notes made in Obsidian since the last scan become suggestions.
    func refreshCatalogIfStale(maxAge: TimeInterval = 60) {
        guard vault != nil else { return }
        if let scannedAt = catalogScannedAt, Date().timeIntervalSince(scannedAt) < maxAge { return }
        scanCatalog()
    }

    /// The note being edited, as saved: its tags and values become suggestions in other notes.
    func updateCatalog(file: URL, source: String) {
        guard let vault, let path = vault.vaultPath(of: file) else { return }
        let note = VaultCatalog.Note(
            name: file.deletingPathExtension().lastPathComponent, path: path, modifiedAt: Date())
        catalog.update(note, source: source)
        onCatalogChanged?()
    }

    /// A renamed or moved note is suggested under its new name at once, not after the next scan.
    func fileMoved(from old: URL, to new: URL, source: String) {
        guard let vault else { return }
        if let path = vault.vaultPath(of: old) { catalog.remove(path: path) }
        updateCatalog(file: new, source: source)
    }

    // MARK: - Images

    struct ResolvedImage {
        let url: URL
        let size: CGSize
    }

    /// The file an embed names and the size to draw it at, or nil when it cannot be found or read.
    func image(for embed: NoteEmbed) -> ResolvedImage? {
        guard let url = resolve(embed.target), let natural = NoteImageCache.shared.load(url)?.size,
              natural.width > 0, natural.height > 0
        else { return nil }
        let maxWidth = max(80, availableWidth)
        let maxHeight: CGFloat = 360
        var width = min(CGFloat(embed.width ?? Int(natural.width)), maxWidth)
        var height = embed.height.map { CGFloat($0) } ?? width * natural.height / natural.width
        if embed.width == nil, height > maxHeight {
            height = maxHeight
            width = height * natural.width / natural.height
        }
        return ResolvedImage(url: url, size: CGSize(width: width.rounded(), height: height.rounded()))
    }

    private func resolve(_ target: String) -> URL? {
        if let vault {
            return vault.resolve(target, fromNoteIn: notesDirectory, settings: settings, index: index)
        }
        let decoded = target.removingPercentEncoding ?? target
        let url = notesDirectory.appendingPathComponent(decoded)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Attachments

    /// Copies files into the attachments folder and returns one embed per file.
    func importFiles(_ urls: [URL]) -> [String] {
        urls.compactMap { (source: URL) -> String? in
            // A file already in the vault is linked where it is, as Obsidian does.
            if let vault, vault.vaultPath(of: source) != nil {
                return vault.embed(for: source, fromNoteIn: notesDirectory, settings: settings)
            }
            guard let folder = attachmentFolder() else { return nil }
            let destination = ObsidianVault.availableURL(for: source.lastPathComponent, in: folder)
            do { try FileManager.default.copyItem(at: source, to: destination) } catch {
                NSSound.beep()
                return nil
            }
            return embed(for: destination)
        }
    }

    /// Saves pasted image data as `Pasted image <timestamp>.png` and returns its embed.
    func importImage(_ data: Data, ext: String) -> String? {
        guard let folder = attachmentFolder() else { return nil }
        let destination = ObsidianVault.availableURL(for: ObsidianVault.pastedImageName(ext: ext), in: folder)
        do { try data.write(to: destination, options: .atomic) } catch {
            NSSound.beep()
            return nil
        }
        return embed(for: destination)
    }

    private func attachmentFolder() -> URL? {
        let folder = vault?.attachmentFolder(settings, forNoteIn: notesDirectory)
            ?? notesDirectory.appendingPathComponent("assets", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            NSSound.beep()
            return nil
        }
    }

    private func embed(for file: URL) -> String {
        if let vault { return vault.embed(for: file, fromNoteIn: notesDirectory, settings: settings) }
        let name = file.lastPathComponent
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        return "![\(name)](assets/\(encoded))"
    }

    // MARK: - Obsidian

    /// `obsidian://open?vault=…&file=…` for a `[[wiki link]]`.
    func obsidianURL(forLink target: String) -> URL? {
        guard let vault else { return nil }
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [
            URLQueryItem(name: "vault", value: vault.name),
            URLQueryItem(name: "file", value: target),
        ]
        return components.url
    }

    /// Opens a note file in Obsidian by its absolute path.
    func openInObsidian(_ file: URL) {
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: file.path)]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }
}

/// Decoded, downsampled images for embeds. NSCache is thread-safe, so layout fragments read it too.
final class NoteImageCache: @unchecked Sendable {
    static let shared = NoteImageCache()

    private final class Entry {
        let image: NSImage
        let modifiedAt: Date?
        init(image: NSImage, modifiedAt: Date?) {
            self.image = image
            self.modifiedAt = modifiedAt
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    private static let maxPixelSize = 2048

    init() { cache.countLimit = 64 }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL)?.image }

    func removeAll() { cache.removeAllObjects() }

    /// Reads the file once per modification; the image's size is in points, retina-aware.
    func load(_ url: URL) -> NSImage? {
        let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let entry = cache.object(forKey: url as NSURL), entry.modifiedAt == modifiedAt { return entry.image }
        guard let image = Self.decode(url) else { return nil }
        cache.setObject(Entry(image: image, modifiedAt: modifiedAt), forKey: url as NSURL)
        return image
    }

    private static func decode(_ url: URL) -> NSImage? {
        if url.pathExtension.lowercased() == "svg" { return NSImage(contentsOf: url) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        // Screenshots are saved at 144 dpi; draw them at the size they had on screen.
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = max(1, dpi / 72)
        var pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? Double(thumbnail.width)
        var pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? Double(thumbnail.height)
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation >= 5 {
            swap(&pixelWidth, &pixelHeight)
        }
        return NSImage(cgImage: thumbnail, size: NSSize(width: pixelWidth / scale, height: pixelHeight / scale))
    }
}
