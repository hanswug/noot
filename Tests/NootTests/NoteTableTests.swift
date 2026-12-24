import AppKit
import XCTest
@testable import Noot

/// Tables: parsing, column sizing, what a cell says, and turning back to source to edit.
@MainActor
final class NoteTableTests: XCTestCase {
    private let source = """
    Before
    | Name | Qty | Note |
    |:--|:-:|--:|
    | **Bold** | 1 | `a\\|b` and `\\.id` |
    | [web](https://a.b) | [[Atlas\\|the plan]] |
    |  | x | one<br>two | extra |

    After
    """

    private func row(_ line: Int, _ text: String, width: CGFloat = 500) -> NoteTableRow? {
        let old = VaultContext.shared.availableWidth
        defer { VaultContext.shared.availableWidth = old }
        VaultContext.shared.availableWidth = width
        let style = NoteMarkdownStyler.style(
            at: line, in: NoteMarkdownParser.parse(text), text: text as NSString, isRevealed: false)
        guard case .table(let row)? = (style.base[.noteBlockDecoration] as? NoteBlockDecoration)?.shape else { return nil }
        return row
    }

    func testParsesTablesWithAlignment() {
        let markdown = NoteMarkdownParser.parse(source)
        XCTAssertEqual(markdown.tables.map(\.lines), [1...5])
        XCTAssertEqual(markdown.tables.first?.alignments, [.leading, .center, .trailing])
        XCTAssertNil(markdown.table(containing: 0))
        XCTAssertNotNil(markdown.table(containing: 5))
        XCTAssertNil(markdown.table(containing: 6))
        let cells = markdown.cellRanges(line: 1).map { (source as NSString).substring(with: $0) }
        XCTAssertEqual(cells, ["Name", "Qty", "Note"])
        XCTAssertTrue(NoteMarkdownParser.parse("a | b\nnot a table").tables.isEmpty)
        XCTAssertTrue(NoteMarkdownParser.parse("```\n|a|\n|-|\n```").tables.isEmpty)
    }

    func testCellsReadAsText() throws {
        XCTAssertEqual(row(3, source)?.cells.map(\.text.string), ["Bold", "1", "a|b and \\.id"])
        let links = try XCTUnwrap(row(4, source))
        XCTAssertEqual(links.cells.map(\.text.string), ["web", "the plan", ""], "a short row is filled up")
        XCTAssertEqual(links.cells[0].text.attribute(.link, at: 0, effectiveRange: nil) as? URL, URL(string: "https://a.b"))
        XCTAssertNil(links.cells[2].source)
        XCTAssertEqual(row(5, source)?.cells.map(\.text.string), ["", "x", "one\ntwo"], "extra cells are dropped")
        let bold = row(3, source)?.cells[0].text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(bold?.fontDescriptor.symbolicTraits.contains(.bold), true)
        XCTAssertNil(row(2, source), "the delimiter line draws nothing")
        XCTAssertEqual(row(1, source)?.isHeader, true)
        XCTAssertEqual(row(5, source)?.isLast, true)
    }

    func testColumnsFitTheWindow() throws {
        XCTAssertEqual(NoteTableLayout.columnWidths(natural: [50, 80], minimum: [40, 40], available: 400), [50, 80])
        XCTAssertEqual(NoteTableLayout.columnWidths(natural: [50, 450], minimum: [50, 100], available: 300), [50, 250])
        XCTAssertEqual(NoteTableLayout.columnWidths(natural: [900, 900], minimum: [200, 200], available: 200), [100, 100])

        let long = "| A | B |\n|---|---|\n| short | \(String(repeating: "many words ", count: 30))|"
        let wide = try XCTUnwrap(row(2, long, width: 900)), narrow = try XCTUnwrap(row(2, long, width: 300))
        XCTAssertLessThanOrEqual(wide.widths.reduce(0, +), 900)
        XCTAssertLessThanOrEqual(narrow.widths.reduce(0, +), 300)
        XCTAssertGreaterThan(narrow.height, wide.height, "narrower wraps taller")
        XCTAssertEqual(narrow.widths, try XCTUnwrap(row(0, long, width: 300)).widths, "every row shares the columns")
        XCTAssertEqual(narrow.column(at: narrow.widths[0] + 5), 1)
        XCTAssertEqual(narrow.column(at: 9999), 1)
    }

    func testFindsTheLinkUnderAPoint() throws {
        let links = try XCTUnwrap(row(4, source))
        let cell = links.textRect(0)
        XCTAssertEqual(links.link(at: CGPoint(x: cell.minX + 4, y: cell.midY)), URL(string: "https://a.b"))
        XCTAssertNil(links.link(at: CGPoint(x: cell.maxX + 1, y: cell.midY)))
        XCTAssertNil(links.link(at: CGPoint(x: 2000, y: cell.midY)))
    }

    func testTheWholeTableTurnsToSource() {
        let markdown = NoteMarkdownParser.parse(source)
        let inRow = NSRange(location: markdown.lines[4].range.location + 3, length: 0)
        XCTAssertEqual(
            NoteRevealPolicy.revealedLines(selection: inRow, markdown: markdown, isFocused: true),
            IndexSet(integersIn: 1...5))
        XCTAssertEqual(
            NoteRevealPolicy.revealedLines(selection: NSRange(location: 0, length: 0), markdown: markdown, isFocused: true),
            IndexSet(integer: 0))
        XCTAssertTrue(NoteRevealPolicy.revealedLines(selection: inRow, markdown: markdown, isFocused: false).isEmpty)
    }

    private final class Editing: NoteTextViewEditing {
        var source: () -> String = { "" }
        var rendersMarkdown: Bool { true }
        var markdown: NoteMarkdown { NoteMarkdownParser.parse(source()) }
        func focusChanged() {}
        func appearanceChanged() {}
        func dragSelectionEnded() {}
    }

    func testTabMovesBetweenCellsAndAddsARow() {
        _ = NSApplication.shared
        let view = NoteTextView(usingTextLayoutManager: true)
        let editing = Editing()
        editing.source = { [unowned view] in view.string }
        view.editing = editing
        view.editorUndoManager = UndoManager()
        view.string = "| A | B |\n|---|---|\n| c |  |"
        func selected() -> String { (view.string as NSString).substring(with: view.selectedRange()) }
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertTab(nil)
        XCTAssertEqual(selected(), "B")
        view.insertTab(nil)
        XCTAssertEqual(selected(), "c", "over the delimiter line")
        view.insertBacktab(nil)
        XCTAssertEqual(selected(), "B")
        view.insertTab(nil)
        view.insertTab(nil)
        view.insertTab(nil)
        XCTAssertTrue(view.string.hasSuffix("| c |  |\n|  |  |"), view.string)
        view.insertText("d", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.string.hasSuffix("\n| d |  |"), view.string)
        XCTAssertEqual(editing.markdown.tables.first?.lines, 0...3)
    }
}
