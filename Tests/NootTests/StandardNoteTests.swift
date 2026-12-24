import Foundation
import XCTest
@testable import Noot

/// Standard notes: their template and folder, the name they take from their text, and filing.
@MainActor
final class StandardNoteTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("standard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func names(_ folder: String = "Stream") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []).sorted()
    }

    private func makeStore(template: String = "") -> NotesFeatureStore {
        let store = NotesFeatureStore(repository: NotesRepository(
            notesDirectory: root.appendingPathComponent("Stream"),
            trashOperation: { try FileManager.default.removeItem(at: $0) }))
        store.noteFactory = {
            var note = NewNote(title: NoteTitle.untitled, source: template, caret: nil)
            note.namesItself = true
            return note
        }
        store.discardsUntouchedNotes = true
        return store
    }

    func testFileNames() {
        XCTAssertEqual(NoteTitle.fileName(for: "intro line\n\n## The ==🔴Plan==\ntext"), "The Plan", "a heading wins")
        XCTAssertEqual(NoteTitle.fileName(for: "---\ntags: x\n---\n- [ ] Call **Anna**\nmore"), "Call Anna")
        XCTAssertEqual(NoteTitle.fileName(for: "# Meeting: Q1/Q2 #plan?"), "Meeting Q1 Q2 plan")
        XCTAssertEqual(NoteTitle.fileName(for: "# [[People/Anna|Anna]] and [[Atlas]]"), "Anna and Atlas")
        XCTAssertEqual(NoteTitle.fileName(for: "![[shot.png]]\nCaption"), "Caption")
        XCTAssertEqual(NoteTitle.fileName(for: "# ...hidden"), "hidden")
        XCTAssertNil(NoteTitle.fileName(for: "---\ntags: x\n---\n#\n\n"))
        let long = NoteTitle.fileName(for: String(repeating: "wörd ", count: 80))
        XCTAssertLessThanOrEqual(long?.utf8.count ?? 999, 200)
        XCTAssertEqual(long?.hasSuffix("wörd"), true, "cut between words")
    }

    func testReadsObsidiansNewNoteSettings() throws {
        try write(".obsidian/app.json", #"{"newFileLocation":"folder","newFileFolderPath":"Inbox","newFileTemplate":"T/New"}"#)
        try write(".obsidian/zk-prefixer.json", #"{"folder":"Stream","template":"T/Unique"}"#)
        try write("T/New.md", "---\nmade: {{date:YYYY}}\n---\n# {{title}}")
        try write("T/Unique.md", "u {{title}}")
        var vault = ObsidianVault(root: root)
        XCTAssertEqual(vault.noteFolderPath(vault.readSettings()), "Stream")
        vault.defaultKind = .standard
        XCTAssertEqual(vault.noteFolderPath(vault.readSettings()), "Inbox")

        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let note = vault.newNote(.standard, at: date)
        XCTAssertEqual(note.title, "Untitled")
        XCTAssertEqual(note.source, "---\nmade: 2026\n---\n# ")
        XCTAssertTrue(note.namesItself)
        XCTAssertTrue(vault.newNote(.unique, at: date).source.hasPrefix("u 2026"))

        vault.overrides.standardTemplatePath = ""
        XCTAssertEqual(vault.newNote(.standard, at: date).source, "")
        vault.overrides = .init()
        XCTAssertEqual(vault.defaultKind, .standard, "dropping overrides keeps what ⌘N makes")
    }

    func testPreferencesKeepTheKindAndOldOverridesStillLoad() throws {
        let suite = "noot-kind-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(root.path, forKey: "obsidianVaultPath")
        defaults.set(Data("{}".utf8), forKey: "obsidianVaultOverrides")
        XCTAssertEqual(VaultPreferences.load(defaults)?.defaultKind, .unique)
        VaultPreferences.save(ObsidianVault(root: root, defaultKind: .standard), defaults)
        XCTAssertEqual(VaultPreferences.load(defaults)?.defaultKind, .standard)
    }

    func testTakesItsNameOnceOnLeaving() async throws {
        let store = makeStore()
        _ = await store.start()
        _ = await store.create()
        store.updateSource("# First idea\nbody")
        _ = await store.flush()
        XCTAssertEqual(names(), ["Untitled.md"], "not while it is being written")
        await store.nameActiveNote()
        XCTAssertEqual(names(), ["First idea.md"])
        XCTAssertEqual(store.activeID?.rawValue, "First idea.md")

        store.updateSource("# Another heading\nbody")
        await store.nameActiveNote()
        _ = await store.create()
        XCTAssertEqual(names(), ["First idea.md", "Untitled.md"], "the name stays")
    }

    func testLeavingByNewNoteNamesAndClashesGetASuffix() async throws {
        let store = makeStore()
        _ = await store.start()
        for _ in 0..<2 {
            _ = await store.create()
            store.updateSource("Same line")
        }
        _ = await store.create()
        XCTAssertEqual(names(), ["Same line 2.md", "Same line.md", "Untitled.md"])
    }

    func testTheTemplatesHeadingIsNotAName() async throws {
        let store = makeStore(template: "# Log\n")
        _ = await store.start()
        _ = await store.create()
        await store.nameActiveNote()
        XCTAssertEqual(names(), ["Untitled.md"])
        _ = await store.create()
        XCTAssertEqual(names().count, 1, "left untouched, it is discarded")
    }

    func testANameGivenByHandWins() async throws {
        let store = makeStore()
        _ = await store.start()
        _ = await store.create()
        store.updateSource("# Heading")
        _ = await store.rename(try XCTUnwrap(store.activeID), to: "Mine")
        await store.nameActiveNote()
        XCTAssertEqual(names(), ["Mine.md"])
    }

    func testANoteWithoutTheFlagIsNeverRenamed() async throws {
        try write("Stream/Untitled.md", "# From Obsidian")
        let store = makeStore()
        _ = await store.start()
        await store.nameActiveNote()
        XCTAssertEqual(names(), ["Untitled.md"])
        store.resumeUnnamed(root.appendingPathComponent("Stream/Untitled.md"))
        await store.nameActiveNote()
        XCTAssertEqual(names(), ["From Obsidian.md"], "one left from last time still gets its name")
    }

    func testMovesTheOpenNoteWithoutOverwriting() async throws {
        try write("Stream/older.md", "older")
        try write("Projects/Plan.md", "already here")
        let store = makeStore()
        _ = await store.start()
        _ = await store.create()
        store.updateSource("# Plan\nmine")
        var moved: (URL, URL)?
        store.onFileMoved = { from, to, _ in moved = (from, to) }
        let done = await store.moveActiveNote(to: root.appendingPathComponent("Projects"))
        XCTAssertTrue(done)
        XCTAssertEqual(names("Projects"), ["Plan 2.md", "Plan.md"])
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Projects/Plan.md"), encoding: .utf8), "already here")
        XCTAssertEqual(names(), ["older.md"])
        XCTAssertEqual(store.activeID?.rawValue, "older.md")
        XCTAssertEqual(moved?.1.lastPathComponent, "Plan 2.md")
    }

    func testUniqueNamesAreToldByTheFormat() {
        func matches(_ name: String, _ format: String) -> Bool {
            name.range(of: ObsidianVault.uniqueNamePattern(format: format), options: .regularExpression) != nil
        }
        for name in ["202612241328", "202601010101", "202612241328 2"] {
            XCTAssertTrue(matches(name, "YYYYMMDDHHmm"), name)
        }
        for name in ["Project Atlas", "2026-12-24", "2026", "202612241328 Meeting", "20261224132800"] {
            XCTAssertFalse(matches(name, "YYYYMMDDHHmm"), name)
        }
        XCTAssertTrue(matches("2 May 2026 9.05", "D MMMM YYYY H.mm"))
        XCTAssertTrue(matches("Log 2026-12-24", "[Log] YYYY-MM-DD"))
        XCTAssertFalse(matches("Plan 2026-12-24", "[Log] YYYY-MM-DD"), "literal words stay literal")
    }

    func testPickerTitles() async throws {
        try write("Stream/202612241328.md", "![[scan.pdf]]\n![](photo.png)\nWhat it is about")
        try write("Stream/202612241329.md", "![[photo.png|300]]")
        try write("Stream/Atlas.md", "# Another heading")
        let pattern = ObsidianVault.uniqueNamePattern(format: "YYYYMMDDHHmm")
        let store = NotesFeatureStore(repository: NotesRepository(
            notesDirectory: root.appendingPathComponent("Stream"),
            showsFirstLine: { $0.range(of: pattern, options: .regularExpression) != nil }))
        _ = await store.start()
        XCTAssertEqual(Set(store.summaries.map(\.displayTitle)), ["What it is about", "202612241329", "Atlas"])
        _ = await store.select(NoteID(rawValue: "Atlas.md"))
        XCTAssertEqual(store.activeTitle, "Atlas", "the window says what the picker says")
    }

    func testListsEveryFolderButHiddenOnes() throws {
        for path in ["Stream/a.md", "Projects/Atlas/b.md", ".obsidian/app.json", ".trash/c.md"] { try write(path, "{}") }
        XCTAssertEqual(ObsidianVault(root: root).folders(), ["", "Projects", "Projects/Atlas", "Stream"])
    }
}
