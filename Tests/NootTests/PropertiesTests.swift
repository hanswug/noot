import Foundation
import XCTest
@testable import Noot

final class PropertiesTests: XCTestCase {
    private let note = """
    ---
    # kept comment
    created: 2026-12-19 07:45
    tags:
      - stream
      - "#idea"
    relationships:
      - "[[Project Atlas]]"
      - "[[People/Anna|Anna]]"
    mood: [calm, 'focused, mostly']
    done: false
    source: [[Inline Link]]
    nested:
      a: 1
    quote: |
      line one
    empty:
    ---
    # Morning
    body #inline
    """

    func testParsesObsidianProperties() throws {
        let located = try XCTUnwrap(Frontmatter.locate(in: note))
        let frontmatter = located.frontmatter
        XCTAssertEqual(frontmatter.properties.map(\.key),
                       ["created", "tags", "relationships", "mood", "done", "source", "nested", "quote", "empty"])
        XCTAssertEqual(frontmatter["created"], .text("2026-12-19 07:45"))
        XCTAssertEqual(frontmatter["tags"], .list(["stream", "#idea"]))
        XCTAssertEqual(frontmatter["relationships"], .list(["[[Project Atlas]]", "[[People/Anna|Anna]]"]))
        XCTAssertEqual(frontmatter["mood"], .list(["calm", "focused, mostly"]))
        XCTAssertEqual(frontmatter["done"], .bool(false))
        XCTAssertEqual(frontmatter["source"], .text("[[Inline Link]]"))
        XCTAssertEqual(frontmatter["nested"], .raw)
        XCTAssertEqual(frontmatter["quote"], .raw)
        XCTAssertEqual(frontmatter["empty"], .empty)
        XCTAssertEqual((note as NSString).substring(from: NSMaxRange(located.range)), "# Morning\nbody #inline")
    }

    func testEditingOnePropertyKeepsEveryOtherLine() throws {
        var frontmatter = try XCTUnwrap(Frontmatter.locate(in: note)).frontmatter
        frontmatter.set("relationships", to: .list(["[[Project Atlas]]", "[[New: Note]]"]))
        let edit = try XCTUnwrap(frontmatter.edit(for: note))
        let updated = (note as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        XCTAssertEqual(updated, note.replacingOccurrences(
            of: "  - \"[[People/Anna|Anna]]\"", with: "  - \"[[New: Note]]\""))
    }

    func testUnchangedFrontmatterNeedsNoEdit() throws {
        var frontmatter = try XCTUnwrap(Frontmatter.locate(in: note)).frontmatter
        XCTAssertNil(frontmatter.edit(for: note))
        frontmatter.set("done", to: .bool(false))
        XCTAssertNil(frontmatter.edit(for: note))
        frontmatter.set("nested", to: .text("flattened")) // raw values are never overwritten
        XCTAssertNil(frontmatter.edit(for: note))
    }

    func testAddRenameRemove() throws {
        var frontmatter = Frontmatter()
        frontmatter.set("tags", to: .list(["stream"]))
        frontmatter.set("status", to: .text("In progress"))
        frontmatter.set("relationships", to: .list([PropertyLink.value(for: "Atlas")]))
        XCTAssertTrue(frontmatter.rename("status", to: "state"))
        XCTAssertFalse(frontmatter.rename("state", to: "tags"))
        let edit = try XCTUnwrap(frontmatter.edit(for: "# Hi\n"))
        XCTAssertEqual(edit.range, NSRange(location: 0, length: 0))
        XCTAssertEqual(edit.replacement, """
        ---
        tags:
          - stream
        state: In progress
        relationships:
          - "[[Atlas]]"
        ---

        """)

        let source = edit.replacement + "# Hi\n"
        var located = try XCTUnwrap(Frontmatter.locate(in: source)).frontmatter
        located.remove("tags")
        located.remove("state")
        located.remove("relationships")
        let removal = try XCTUnwrap(located.edit(for: source))
        XCTAssertEqual((source as NSString).replacingCharacters(in: removal.range, with: removal.replacement), "# Hi\n")
    }

    func testRoundTripOfQuotedValues() throws {
        var frontmatter = Frontmatter()
        let tricky = ["true", "a: b", "#tag", "- dash", "it's", "say \"hi\"", "", " padded", "plain words"]
        frontmatter.set("list", to: .list(tricky.filter { !$0.isEmpty }))
        frontmatter.set("text", to: .text("x # y"))
        let reparsed = try XCTUnwrap(Frontmatter.locate(in: frontmatter.serialized())).frontmatter
        XCTAssertEqual(reparsed["list"], .list(tricky.filter { !$0.isEmpty }))
        XCTAssertEqual(reparsed["text"], .text("x # y"))
        XCTAssertEqual(Frontmatter.quotedIfNeeded("plain words"), "plain words")
        XCTAssertEqual(Frontmatter.quotedIfNeeded("[[Note]]"), "\"[[Note]]\"")
    }

    func testNoteWithoutFrontmatter() {
        XCTAssertNil(Frontmatter.locate(in: "# Title\n---\nnot: frontmatter\n---\n"))
        XCTAssertNil(Frontmatter.locate(in: "---\nunclosed: yes\n"))
        XCTAssertNil(Frontmatter().edit(for: "# Title"))
    }

    func testNoteEndingAtClosingDelimiter() throws {
        let source = "---\na: 1\n---"
        var frontmatter = try XCTUnwrap(Frontmatter.locate(in: source)).frontmatter
        frontmatter.set("a", to: .text("2"))
        let edit = try XCTUnwrap(frontmatter.edit(for: source))
        XCTAssertEqual((source as NSString).replacingCharacters(in: edit.range, with: edit.replacement), "---\na: 2\n---")
    }

    func testLinksAndTags() {
        XCTAssertEqual(PropertyLink("[[People/Anna|Anna]]")?.target, "People/Anna")
        XCTAssertEqual(PropertyLink("[[People/Anna|Anna]]")?.displayName, "Anna")
        XCTAssertEqual(PropertyLink("[[People/Anna]]")?.displayName, "Anna")
        XCTAssertNil(PropertyLink("Anna"))
        XCTAssertNil(PropertyLink("[[]]"))
        XCTAssertEqual(PropertyTag.normalized("##deep work"), "deep-work")
    }

    // MARK: - Types

    func testTypesFromVaultBuiltInsAndValues() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PropertyTypes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try Data(#"{"types":{"relationships":"multitext","rating":"number","bogus":"nope"}}"#.utf8)
            .write(to: root.appendingPathComponent(".obsidian/types.json"))
        let types = PropertyTypes.load(from: ObsidianVault(root: root))
        XCTAssertEqual(types.type(of: "relationships", value: .empty), .multitext)
        XCTAssertEqual(types.type(of: "rating", value: .text("x")), .number)
        XCTAssertEqual(types.type(of: "tags", value: .empty), .tags)
        XCTAssertEqual(types.type(of: "bogus", value: .text("2026-12-19")), .date)
        XCTAssertEqual(types.type(of: "when", value: .text("2026-12-19T07:45")), .datetime)
        XCTAssertEqual(types.type(of: "done", value: .bool(true)), .checkbox)
        XCTAssertEqual(types.type(of: "list", value: .list([])), .multitext)
        XCTAssertEqual(types.type(of: "note", value: .text("hello")), .text)
    }

    func testConversionBetweenTypes() {
        XCTAssertEqual(Frontmatter.Value.text("a").converted(to: .multitext), .list(["a"]))
        XCTAssertEqual(Frontmatter.Value.list(["a", "b"]).converted(to: .tags), .list(["a", "b"]))
        XCTAssertEqual(Frontmatter.Value.list(["a", "b"]).converted(to: .text), .text("a, b"))
        XCTAssertEqual(Frontmatter.Value.text("true").converted(to: .checkbox), .bool(true))
        XCTAssertEqual(Frontmatter.Value.text("2026-12-19T07:45").converted(to: .date), .text("2026-12-19"))
        XCTAssertEqual(Frontmatter.Value.text("soon").converted(to: .number), .empty)
        XCTAssertEqual(Frontmatter.Value.raw.converted(to: .text), .raw)
    }

    // MARK: - Catalog

    func testCatalogSuggestions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VaultCatalog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "Projects/Project Atlas.md": "---\ntags: [work, atlas]\nstatus: Active\n---\nNotes #planning",
            "People/Anna.md": "---\ntags:\n  - people\nstatus: Active\n---\n",
            "00 – Stream/202612190745.md": "---\ntags: work\nrelationships:\n  - \"[[Project Atlas]]\"\n---\n`#notatag` #idea #1\n```\n#code\n```",
            ".obsidian/ignored.md": "#hidden",
        ]
        for (path, contents) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: url)
        }
        let catalog = VaultCatalog.scan(root)
        XCTAssertEqual(Set(catalog.notes.map(\.name)), ["Project Atlas", "Anna", "202612190745"])
        XCTAssertEqual(catalog.tags, ["work": 2, "atlas": 1, "planning": 1, "people": 1, "idea": 1])
        XCTAssertEqual(catalog.suggestTags("w"), ["work"])
        XCTAssertEqual(catalog.suggestTags("", excluding: ["work"]).first, "atlas")
        XCTAssertEqual(catalog.suggestNotes("atl").first?.name, "Project Atlas")
        XCTAssertEqual(catalog.suggestNotes("people").first?.name, "Anna")
        XCTAssertEqual(catalog.suggestKeys("st"), ["status"])
        XCTAssertEqual(catalog.suggestValues(for: "status", query: ""), ["Active"])
        XCTAssertEqual(catalog.note(for: PropertyLink("[[Project Atlas]]")!)?.path, "Projects/Project Atlas.md")
        XCTAssertEqual(catalog.note(for: PropertyLink("[[People/Anna|A]]")!)?.name, "Anna")
    }
}
