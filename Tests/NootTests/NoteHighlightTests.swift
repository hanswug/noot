import AppKit
import XCTest
@testable import Noot

/// `==text==` and Obsidian 1.16's coloured `==🔴text==`.
@MainActor
final class NoteHighlightTests: XCTestCase {
    private func spans(_ source: String) -> [(NoteHighlight, String)] {
        let markdown = NoteMarkdownParser.parse(source)
        return markdown.lines.flatMap { markdown.inlines(of: $0) }.compactMap { inline in
            guard case .highlight(let color) = inline.kind else { return nil }
            return (color, (source as NSString).substring(with: inline.contentRange))
        }
    }

    private func edit(_ action: NoteEditAction, _ source: String, _ location: Int, _ length: Int) -> (String, String)? {
        guard let plan = NoteMarkdownEditing.plan(
            action, source: source, selection: NSRange(location: location, length: length),
            markdown: NoteMarkdownParser.parse(source)) else { return nil }
        let result = (source as NSString).replacingCharacters(in: plan.range, with: plan.replacement)
        return (result, (result as NSString).substring(with: plan.selection))
    }

    func testReadsEveryColourAndKeepsTheCircleOutOfTheText() {
        for color in NoteHighlight.allCases {
            let found = spans("a ==\(color.marker)some words== b")
            XCTAssertEqual(found.map(\.0), [color])
            XCTAssertEqual(found.map(\.1), ["some words"])
        }
        XCTAssertEqual(spans("==🟥square==").map(\.0), [.red], "Obsidian reads squares too")
        XCTAssertEqual(spans("==🎉party==").map(\.1), ["🎉party"], "any other emoji is text")
        XCTAssertEqual(spans("==one== and ==🔵two==").map(\.1), ["one", "two"])
        XCTAssertEqual(spans("**bold ==🟢both==**").map(\.0), [.green])
    }

    func testWhatIsNotAHighlight() {
        for source in ["a == b == c", "x = 1", "====", "`==code==`", "=== heading ===", "==open"] {
            XCTAssertTrue(spans(source).isEmpty, source)
        }
    }

    func testTogglesColoursAndRecolours() throws {
        let plain = try XCTUnwrap(edit(.toggleInline(.highlight), "a word b", 2, 4))
        XCTAssertEqual(plain.0, "a ==word== b")
        XCTAssertEqual(plain.1, "word")
        let red = try XCTUnwrap(edit(.highlight(.red), "a word b", 2, 4))
        XCTAssertEqual(red.0, "a ==🔴word== b")
        XCTAssertEqual(red.1, "word")
        XCTAssertEqual(edit(.highlight(.blue), "a ==🔴word== b", 6, 4)?.0, "a ==🔵word== b")
        XCTAssertEqual(edit(.highlight(.plain), "a ==🔴word== b", 7, 0)?.0, "a ==word== b")
        XCTAssertEqual(edit(.highlight(.red), "a ==🔴word== b", 6, 4)?.0, "a word b", "its own colour takes it off")
        XCTAssertEqual(edit(.toggleInline(.highlight), "a ==🔴word== b", 8, 0)?.0, "a word b", "⇧⌘H removes any colour")
    }

    func testFormattingAndStyle() {
        let source = "a ==🟣word=="
        let markdown = NoteMarkdownParser.parse(source)
        let formatting = NoteMarkdownEditing.formatting(
            source: source, selection: NSRange(location: 7, length: 0), markdown: markdown)
        XCTAssertEqual(formatting.highlight, .purple)
        let runs = NoteMarkdownStyler.style(at: 0, in: markdown, text: source as NSString, isRevealed: false).runs
        XCTAssertTrue(runs.contains { $0.range == NSRange(location: 6, length: 4) && $0.attributes[.backgroundColor] != nil })
        XCTAssertTrue(runs.contains {
            $0.range == NSRange(location: 2, length: 4) && $0.attributes[.foregroundColor] as? NSColor == .clear
        }, "== and the circle hide together")
    }

    func testMenuChecksTheCurrentColour() {
        XCTAssertEqual(NoteHighlightMenu.make(current: nil) { _ in }.items.count, 7)
        let menu = NoteHighlightMenu.make(current: .green) { _ in }
        XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["Green"])
        XCTAssertEqual(menu.items.last?.title, "Remove Highlight")
    }
}
