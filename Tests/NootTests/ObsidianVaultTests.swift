import Foundation
import XCTest
@testable import Noot

final class ObsidianVaultTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return calendar
    }

    /// 2026-12-19 07:45:12.345 in Amsterdam, a Saturday.
    private var date: Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 19, hour: 7, minute: 45, second: 12, nanosecond: 345_000_000))!
    }

    private func makeVault(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ObsidianVaultTests-\(UUID().uuidString)", isDirectory: true)
        for (path, contents) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        return root
    }

    // MARK: - Moment

    func testMomentTokens() {
        let format = { MomentFormat.string(from: self.date, format: $0, calendar: self.calendar, locale: Locale(identifier: "en_US")) }
        XCTAssertEqual(format("YYYYMMDDHHmm"), "202612190745")
        XCTAssertEqual(format("YYYY-MM-DD HH:mm:ss.SSS"), "2026-12-19 07:45:12.345")
        XCTAssertEqual(format("dddd, MMMM Do YYYY"), "Saturday, December 19th 2026")
        XCTAssertEqual(format("ddd D MMM YY h:mm a"), "Sat 19 Dec 26 7:45 am")
        XCTAssertEqual(format("[Week] WW, gggg"), "Week 51, gggg")
        XCTAssertEqual(format("[YYYY] YYYY"), "YYYY 2026")
        XCTAssertEqual(format("Z"), "+01:00")
    }

    // MARK: - Settings

    func testReadsUniqueNoteSettingsAndTemplate() throws {
        let root = try makeVault([
            ".obsidian/zk-prefixer.json": #"{"folder":"00 – Stream","format":"YYYYMMDDHHmm","template":"Templates/Stream"}"#,
            ".obsidian/templates.json": #"{"folder":"Templates","dateFormat":"DD-MM-YYYY"}"#,
            ".obsidian/app.json": #"{"attachmentFolderPath":"99 – Attachments"}"#,
            "Templates/Stream.md": "---\ncreated: {{date}} {{time}}\n---\n# {{title}}\n\n<% tp.file.cursor() %>\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = ObsidianVault(root: root)
        let settings = vault.readSettings()
        XCTAssertEqual(vault.noteFolderPath(settings), "00 – Stream")
        XCTAssertEqual(vault.noteFolder(settings).lastPathComponent, "00 – Stream")
        XCTAssertEqual(
            vault.attachmentFolder(settings, forNoteIn: vault.noteFolder(settings)).lastPathComponent,
            "99 – Attachments")

        let note = vault.newNote(at: date, calendar: calendar)
        XCTAssertEqual(note.title, "202612190745")
        XCTAssertEqual(note.source, "---\ncreated: 19-12-2026 07:45\n---\n# 202612190745\n\n\n")
        XCTAssertEqual(note.caret, ("---\ncreated: 19-12-2026 07:45\n---\n# 202612190745\n\n" as NSString).length)
    }

    func testBusyMinuteTemplateSaysTheSuffixedName() throws {
        let root = try makeVault([
            ".obsidian/zk-prefixer.json": #"{"folder":"Stream","template":"Tpl"}"#,
            "Tpl.md": "# {{title}} / <% tp.file.title %>\n",
            "Stream/202612190745.md": "first",
            "Stream/202612190745 2.md": "second",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = ObsidianVault(root: root)
        let note = vault.newNote(at: date, calendar: calendar)
        XCTAssertEqual(note.title, "202612190745 3")
        XCTAssertEqual(note.source, "# 202612190745 3 / 202612190745 3\n")

        // The repository then writes it under exactly that name.
        let repository = NotesRepository(notesDirectory: root.appendingPathComponent("Stream"))
        let document = try repository.create(title: note.title, source: note.source)
        XCTAssertEqual(document.id.rawValue, "202612190745 3.md")
    }

    func testOverridesWinAndDefaultsApply() throws {
        let root = try makeVault(["Inbox/Tpl.md": "{{date:YYYY}}"])
        defer { try? FileManager.default.removeItem(at: root) }
        var vault = ObsidianVault(root: root)
        let settings = vault.readSettings()
        XCTAssertEqual(vault.nameFormat(settings), "YYYYMMDDHHmm")
        XCTAssertEqual(vault.noteFolder(settings).standardizedFileURL, root.standardizedFileURL)
        XCTAssertNil(vault.templateURL(settings))
        XCTAssertEqual(vault.newNote(at: date, calendar: calendar).source, "")

        vault.overrides = .init(noteFolder: "Inbox", nameFormat: "YYYY-MM-DD HHmm", templatePath: "Inbox/Tpl.md")
        let note = vault.newNote(at: date, calendar: calendar)
        XCTAssertEqual(note.title, "2026-12-19 0745")
        XCTAssertEqual(note.source, "2026")
        XCTAssertNil(note.caret)
    }

    func testAttachmentFolderRules() throws {
        let root = try makeVault([:])
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = ObsidianVault(root: root)
        let notes = root.appendingPathComponent("00 – Stream", isDirectory: true)
        var settings = ObsidianVault.Settings()
        XCTAssertEqual(vault.attachmentFolder(settings, forNoteIn: notes).path, vault.root.path)
        settings.attachmentFolderPath = "./"
        XCTAssertEqual(vault.attachmentFolder(settings, forNoteIn: notes), notes)
        settings.attachmentFolderPath = "./assets"
        XCTAssertEqual(vault.attachmentFolder(settings, forNoteIn: notes).lastPathComponent, "assets")
    }

    func testEmbedsFollowLinkSettings() throws {
        let root = try makeVault([:])
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = ObsidianVault(root: root)
        let notes = vault.root.appendingPathComponent("00 – Stream")
        let file = vault.root.appendingPathComponent("99 – Attachments/Pasted image 1.png")
        var settings = ObsidianVault.Settings()
        XCTAssertEqual(vault.embed(for: file, fromNoteIn: notes, settings: settings), "![[Pasted image 1.png]]")
        settings.newLinkFormat = "absolute"
        XCTAssertEqual(vault.embed(for: file, fromNoteIn: notes, settings: settings), "![[99 – Attachments/Pasted image 1.png]]")
        settings.newLinkFormat = "relative"
        XCTAssertEqual(vault.embed(for: file, fromNoteIn: notes, settings: settings), "![[../99 – Attachments/Pasted image 1.png]]")
        settings.useMarkdownLinks = true
        XCTAssertEqual(
            vault.embed(for: file, fromNoteIn: notes, settings: settings),
            "![](../99%20%E2%80%93%20Attachments/Pasted%20image%201.png)")
    }

    func testAvailableURLAndPastedName() throws {
        let root = try makeVault(["a/photo.png": "x", "a/photo 1.png": "x"])
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("a")
        XCTAssertEqual(ObsidianVault.availableURL(for: "photo.png", in: folder).lastPathComponent, "photo 2.png")
        XCTAssertEqual(ObsidianVault.availableURL(for: "new.png", in: folder).lastPathComponent, "new.png")
        XCTAssertEqual(
            ObsidianVault.pastedImageName(at: date, calendar: calendar), "Pasted image 20261219074512.png")
    }

    func testResolvesEmbedsByPathAndByName() throws {
        let root = try makeVault(["99 – Attachments/cat.png": "x", "deep/nested/dog.jpg": "x"])
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = ObsidianVault(root: root)
        var settings = ObsidianVault.Settings()
        settings.attachmentFolderPath = "99 – Attachments"
        let notes = root.appendingPathComponent("00 – Stream")
        XCTAssertEqual(vault.resolve("cat.png", fromNoteIn: notes, settings: settings, index: nil)?.lastPathComponent, "cat.png")
        XCTAssertNil(vault.resolve("dog.jpg", fromNoteIn: notes, settings: settings, index: nil))
        let index = VaultFileIndex(root: root)
        XCTAssertEqual(VaultFileIndex.scan(root)["dog.jpg"]?.lastPathComponent, "dog.jpg")
        _ = index.lookup("dog.jpg") // starts the background build
        let built = expectation(description: "index built")
        index.onRebuilt = { built.fulfill() }
        index.rebuild()
        wait(for: [built], timeout: 5)
        XCTAssertEqual(vault.resolve("dog.jpg", fromNoteIn: notes, settings: settings, index: index)?.lastPathComponent, "dog.jpg")
    }

    func testSafeFileName() {
        XCTAssertEqual(ObsidianVault.safeFileName("2026/12/19 07:45"), "2026-12-19 07-45")
        XCTAssertEqual(ObsidianVault.safeFileName("  "), "Untitled")
    }

    // MARK: - Templates

    func testTemplaterSubset() {
        let template = """
        <% tp.date.now("YYYY-MM-DD") %> <% tp.date.now("ddd", 1) %>
        <%- tp.file.title %>
        folder: <% tp.file.folder(true) %>
        <% tp.unknown.thing %> <%* tR += "x" %>
        """
        let rendered = ObsidianTemplate.render(
            template, title: "T", date: date, calendar: calendar, folder: "00 – Stream")
        XCTAssertEqual(rendered.text, "2026-12-19 SunT\nfolder: 00 – Stream\n<% tp.unknown.thing %> <%* tR += \"x\" %>")
        XCTAssertNil(rendered.caret)
    }

    func testCoreVariablesKeepUnknownOnes() {
        let rendered = ObsidianTemplate.render(
            "{{title}} {{ date:YYYY }} {{time}} {{other}}", title: "N", date: date, calendar: calendar)
        XCTAssertEqual(rendered.text, "N 2026 07:45 {{other}}")
    }

    // MARK: - Embeds and frontmatter

    func testParsesEmbeds() {
        XCTAssertEqual(NoteEmbed.parse(line: "![[Pasted image 1.png]]"), NoteEmbed(target: "Pasted image 1.png", width: nil, height: nil))
        XCTAssertEqual(NoteEmbed.parse(line: "  ![[a/b.JPG|300]] "), NoteEmbed(target: "a/b.JPG", width: 300, height: nil))
        XCTAssertEqual(NoteEmbed.parse(line: "![[b.png|300x200]]"), NoteEmbed(target: "b.png", width: 300, height: 200))
        XCTAssertEqual(NoteEmbed.parse(line: "![alt](my%20pic.png)"), NoteEmbed(target: "my pic.png", width: nil, height: nil))
        XCTAssertEqual(NoteEmbed.parse(line: "![alt|120](<my pic.png>)"), NoteEmbed(target: "my pic.png", width: 120, height: nil))
        XCTAssertNil(NoteEmbed.parse(line: "![[Some note]]"))
        XCTAssertNil(NoteEmbed.parse(line: "text ![[a.png]]"))
        XCTAssertNil(NoteEmbed.parse(line: "![](https://example.com/a.png)"))
        XCTAssertNil(NoteEmbed.parse(line: "![[a.png]] and ![[b.png]]"))
    }

    func testFrontmatter() {
        XCTAssertEqual(NoteFrontmatter.range(lines: ["---", "a: 1", "---", "body"]), 0...2)
        XCTAssertNil(NoteFrontmatter.range(lines: ["---", "a: 1"]))
        XCTAssertNil(NoteFrontmatter.range(lines: ["body", "---"]))
        XCTAssertEqual(NoteFrontmatter.strip("---\na: 1\n---\n# Hi"), "# Hi")
        XCTAssertEqual(NoteFrontmatter.strip("# Hi\n---\n"), "# Hi\n---\n")
    }
}
