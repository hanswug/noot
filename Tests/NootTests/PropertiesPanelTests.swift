import AppKit
import XCTest
@testable import Noot

/// The Properties panel's rules: which editor and suggestions a row gets, the catalog kept
/// current as a note changes, and the hidden YAML the text view keeps the caret out of.
@MainActor
final class PropertiesPanelTests: XCTestCase {
    private let note = "---\ntype: log\ntags:\n  - stream\nrelationships:\n---\n# Body\n"

    private func row(
        _ key: String, _ value: Frontmatter.Value, _ type: PropertyType,
        links: Bool = false, vocabulary: Bool = false
    ) -> PropertyRowData {
        PropertyRowData(
            key: key, value: value, type: type,
            profile: VaultCatalog.ValueProfile(mostlyLinks: links, isVocabulary: vocabulary), rawYAML: "")
    }

    // MARK: - Rows

    func testEditorFollowsTypeNotKeyName() {
        XCTAssertEqual(row("anything", .empty, .tags).editor, .list)
        XCTAssertEqual(row("tags", .text("x"), .text).editor, .text, "a key's name never picks the editor")
        XCTAssertEqual(row("done", .bool(true), .checkbox).editor, .checkbox)
        XCTAssertEqual(row("done", .text("maybe"), .checkbox).editor, .text, "a value that doesn't fit stays editable as text")
        XCTAssertEqual(row("when", .text("2026-12-19"), .date).editor, .date(withTime: false))
        XCTAssertEqual(row("at", .empty, .datetime).editor, .date(withTime: true))
        XCTAssertEqual(row("n", .text("3"), .number).editor, .number)
        XCTAssertEqual(row("x", .list(["a"]), .text).editor, .list, "a list is never flattened into a text field")
        XCTAssertEqual(row("nested", .raw, .multitext).editor, .raw)
        XCTAssertFalse(row("nested", .raw, .text).isFocusable)
    }

    func testSuggestionSourceFollowsProfile() {
        typealias S = PropertySuggester
        let vocabulary = row("type", .empty, .text, vocabulary: true)
        XCTAssertEqual(S.source(for: vocabulary, input: ""), .values(query: ""), "a vocabulary is offered on focus")

        let links = row("relationships", .empty, .multitext, links: true)
        XCTAssertEqual(S.source(for: links, input: ""), .none, "links wait for typing")
        XCTAssertEqual(S.source(for: links, input: "atl"), .notes(query: "atl"))

        let plain = row("source", .empty, .text)
        XCTAssertEqual(S.source(for: plain, input: ""), .none)
        XCTAssertEqual(S.source(for: plain, input: "ht"), .values(query: "ht"))
        XCTAssertEqual(S.source(for: plain, input: "see [[Pro"), .notes(query: "Pro"), "[[ switches to notes")
        XCTAssertEqual(S.source(for: plain, input: "[[Done]] x"), .values(query: "[[Done]] x"), "a closed link is not a query")

        XCTAssertEqual(S.source(for: row("tags", .empty, .tags), input: "#id"), .tags(query: "#id"))
        XCTAssertEqual(S.source(for: row("aliases", .empty, .aliases), input: "x"), .none)
        XCTAssertEqual(S.source(for: row("done", .empty, .checkbox), input: ""), .none)
    }

    func testPickingALinkReplacesOnlyTheOpenBrackets() {
        let link = PropertySuggestion(value: "[[Project Atlas]]", label: "Project Atlas", detail: nil)
        XCTAssertEqual(PropertySuggester.apply(link, to: "see [[Pro"), "see [[Project Atlas]]")
        XCTAssertEqual(PropertySuggester.apply(link, to: "atl"), "[[Project Atlas]]")
        let value = PropertySuggestion(value: "log", label: "log", detail: nil)
        XCTAssertEqual(PropertySuggester.apply(value, to: "lo"), "log")
    }

    // MARK: - Catalog

    func testCatalogUpdateReplacesANotesEntries() {
        var catalog = VaultCatalog()
        let a = VaultCatalog.Note(name: "a", path: "Stream/a.md", modifiedAt: .distantPast)
        let b = VaultCatalog.Note(name: "b", path: "Stream/b.md", modifiedAt: .distantPast)
        catalog.add(a, source: "---\ntype: log\ntags: [x]\n---\n")
        catalog.add(b, source: "---\ntype: log\n---\n")
        XCTAssertEqual(catalog.suggestValues(for: "type", query: ""), ["log"])

        let edited = VaultCatalog.Note(name: "a", path: "Stream/a.md", modifiedAt: Date())
        catalog.update(edited, source: "---\ntype: idea\ntags: [y]\n---\n")
        XCTAssertEqual(Set(catalog.suggestValues(for: "type", query: "")), ["log", "idea"])
        XCTAssertEqual(catalog.suggestTags(""), ["y"], "the old tag is gone with the old text")
        XCTAssertEqual(catalog.notes.map(\.path), ["Stream/a.md", "Stream/b.md"])
        XCTAssertEqual(catalog.notes.count, 2, "updated, not added twice")

        catalog.remove(path: "Stream/b.md")
        XCTAssertEqual(catalog.suggestValues(for: "type", query: ""), ["idea"])
    }

    func testLinkAnchorsAreNotTags() {
        XCTAssertEqual(
            VaultCatalog.inlineTags(in: "entry \\[[1](#2e74e9c1afb3)\\] and [see](note.md#part) #real (#also)"),
            ["real", "also"])
    }

    func testAmbiguousNameLinksByPath() {
        var catalog = VaultCatalog()
        let one = VaultCatalog.Note(name: "Plan", path: "Work/Plan.md", modifiedAt: .distantPast)
        let two = VaultCatalog.Note(name: "Plan", path: "Home/Plan.md", modifiedAt: .distantPast)
        let solo = VaultCatalog.Note(name: "Atlas", path: "Projects/Atlas.md", modifiedAt: .distantPast)
        for note in [one, two, solo] { catalog.add(note, source: "") }
        XCTAssertEqual(catalog.linkTarget(for: solo), "Atlas")
        XCTAssertEqual(catalog.linkTarget(for: one), "Work/Plan")
        XCTAssertEqual(catalog.note(for: PropertyLink("[[Work/Plan]]")!), one, "the written path resolves back")
    }

    // MARK: - Hidden YAML

    func testBlockLengthMatchesTheParser() {
        let text = note as NSString
        let length = NoteFrontmatter.blockLength(in: text)
        XCTAssertEqual(length, text.range(of: "# Body").location)
        let markdown = NoteMarkdownParser.parse(note)
        XCTAssertEqual(NSMaxRange(markdown.lines[markdown.frontmatter!.upperBound].range), length)
        XCTAssertNil(NoteFrontmatter.blockLength(in: "---\nno close\n"))
        XCTAssertNil(NoteFrontmatter.blockLength(in: "# Title\n---\n"))
    }

    func testFrontmatterLinesAreHiddenAndUndecorated() {
        let markdown = NoteMarkdownParser.parse(note)
        for index in markdown.frontmatter! {
            for revealed in [false, true] {
                let style = NoteMarkdownStyler.style(
                    at: index, in: markdown, text: note as NSString, isRevealed: revealed)
                XCTAssertEqual(style.base[.foregroundColor] as? NSColor, .clear)
                XCTAssertLessThan((style.base[.font] as? NSFont)?.pointSize ?? 99, 1)
                XCTAssertNil(style.base[.noteBlockDecoration])
            }
        }
        let body = NoteMarkdownStyler.style(
            at: markdown.frontmatter!.upperBound + 1, in: markdown, text: note as NSString, isRevealed: false)
        XCTAssertNotEqual(body.base[.foregroundColor] as? NSColor, .clear)
    }

    // MARK: - Text view

    private final class Editing: NoteTextViewEditing {
        var rendersMarkdown: Bool { true }
        var source: () -> String = { "" }
        var markdown: NoteMarkdown { NoteMarkdownParser.parse(source()) }
        func focusChanged() {}
        func appearanceChanged() {}
        func dragSelectionEnded() {}
    }

    private var window: NSWindow?
    private let editing = Editing()

    private func makeTextView(_ text: String) -> NoteTextView {
        _ = NSApplication.shared
        let view = NoteTextView(usingTextLayoutManager: true)
        NoteEditorView.configure(view)
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        view.editorUndoManager = UndoManager()
        view.editing = editing
        editing.source = { [unowned view] in view.string }
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.makeFirstResponder(view)
        self.window = window
        view.string = text
        return view
    }

    override func tearDown() {
        window?.orderOut(nil)
        window = nil
        super.tearDown()
    }

    func testCaretAndSelectionsStayOutOfTheYAML() {
        let view = makeTextView(note)
        let end = view.propertiesEnd
        XCTAssertEqual(end, (note as NSString).range(of: "# Body").location)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        XCTAssertEqual(view.selectedRange(), NSRange(location: end, length: 0))
        view.setSelectedRange(NSRange(location: 0, length: (note as NSString).length))
        XCTAssertEqual(view.selectedRange(), NSRange(location: end, length: (note as NSString).length - end), "⌘A selects the body")
    }

    func testCharacterCountLeavesOutTheYAML() {
        XCTAssertEqual(makeTextView(note).bodyLength, ("# Body\n" as NSString).length)
        XCTAssertEqual(makeTextView("---\ntype:\n---\n").bodyLength, 0)
        XCTAssertEqual(makeTextView("plain").bodyLength, 5)
    }

    func testTypingCannotReachTheYAML() {
        let view = makeTextView(note)
        let end = view.propertiesEnd
        view.setSelectedRange(NSRange(location: end, length: 0))
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, note, "⌫ at the start of the body leaves the closing --- alone")
        XCTAssertFalse(view.shouldChangeText(in: NSRange(location: 4, length: 3), replacementString: "x"))
        view.insertText("Hi ", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.string.hasSuffix("---\nHi # Body\n"))
    }

    func testBodyAfterABareClosingDelimiterStartsOnItsOwnLine() {
        let view = makeTextView("---\ntype: log\n---")
        view.setSelectedRange(NSRange(location: view.propertiesEnd, length: 0))
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "---\ntype: log\n---\nx")
    }

    func testPanelEditIsOneUndoStepAndKeepsTheCaret() throws {
        let view = makeTextView(note)
        let caret = (note as NSString).length - 1
        view.setSelectedRange(NSRange(location: caret, length: 0))
        var frontmatter = try XCTUnwrap(Frontmatter.locate(in: view.string)).frontmatter
        XCTAssertTrue(frontmatter.set("tags", to: .list(["stream", "idea"])))
        let edit = try XCTUnwrap(frontmatter.edit(for: view.string))
        XCTAssertTrue(view.performPropertiesEdit(range: edit.range, replacement: edit.replacement))
        XCTAssertTrue(view.string.contains("tags:\n  - stream\n  - idea\n"))
        XCTAssertEqual(view.selectedRange().location, caret + ("  - idea\n" as NSString).length, "the caret stays on its character")
        view.editorUndoManager?.undo()
        XCTAssertEqual(view.string, note)
        view.editorUndoManager?.redo()
        XCTAssertTrue(view.string.contains("  - idea\n"))
    }

    func testFindSeesOnlyTheBody() {
        let view = makeTextView("---\ntype: Body word\n---\nBody text\n")
        let client = NoteFinderClient(textView: view)
        var range = NSRange()
        var boundary: ObjCBool = false
        let hidden = client.string(at: 0, effectiveRange: &range, endsWithSearchBoundary: &boundary)
        XCTAssertEqual(range, NSRange(location: 0, length: view.propertiesEnd))
        XCTAssertTrue(boundary.boolValue, "no match runs from the YAML into the body")
        XCTAssertFalse(hidden.contains("Body"))
        XCTAssertEqual((hidden as NSString).length, view.propertiesEnd, "offsets stay those of the text")
        let body = client.string(at: view.propertiesEnd, effectiveRange: &range, endsWithSearchBoundary: &boundary)
        XCTAssertEqual(body, "Body text\n")
        XCTAssertEqual(NSMaxRange(range), client.stringLength())
        // The calls forwarded dynamically must exist on NSTextView, or highlights silently vanish.
        for name in [
            "visibleCharacterRanges", "rectsForCharacterRange:", "contentViewAtIndex:effectiveCharacterRange:",
            "drawCharactersInRange:forContentView:", "shouldReplaceCharactersInRanges:withStrings:",
            "replaceCharactersInRange:withString:", "didReplaceCharacters",
        ] {
            XCTAssertTrue(view.responds(to: NSSelectorFromString(name)), name)
        }
    }
}
