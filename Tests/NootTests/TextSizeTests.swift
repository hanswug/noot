import AppKit
import XCTest
@testable import Noot

@MainActor
final class TextSizeTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "noot-text-size-tests"

    override func setUp() async throws { defaults = UserDefaults(suiteName: suite) }

    override func tearDown() async throws {
        NoteMarkdownTypography.setTextSize(NoteMarkdownTypography.defaultTextSize, defaults)
        defaults.removePersistentDomain(forName: suite)
    }

    func testOnlyOfferedSizesAreKept() {
        XCTAssertEqual(NoteMarkdownTypography.savedTextSize(defaults), 14)
        NoteMarkdownTypography.setTextSize(18, defaults)
        XCTAssertEqual(NoteMarkdownTypography.savedTextSize(defaults), 18)
        NoteMarkdownTypography.setTextSize(15, defaults)
        XCTAssertEqual(NoteMarkdownTypography.textSize, 18)
        defaults.set(99, forKey: "noteTextSize")
        XCTAssertEqual(NoteMarkdownTypography.savedTextSize(defaults), 14)
    }

    func testEveryFontAndMeasureFollows() throws {
        let source = "text\n# Heading\n- [ ] task\n| a |\n|---|\n| b |"
        let markdown = NoteMarkdownParser.parse(source)
        func style(_ line: Int) -> NoteMarkdownStyler.Attributes {
            NoteMarkdownStyler.style(at: line, in: markdown, text: source as NSString, isRevealed: false).base
        }
        var rowHeights: [CGFloat] = [], indents: [CGFloat] = [], headings: [CGFloat] = []
        for size in NoteMarkdownTypography.textSizes {
            NoteMarkdownTypography.setTextSize(size, defaults)
            NoteMarkdownStyler.invalidateColors()
            XCTAssertEqual((style(0)[.font] as? NSFont)?.pointSize, CGFloat(size))
            headings.append(try XCTUnwrap(style(1)[.font] as? NSFont).pointSize)
            indents.append(try XCTUnwrap(style(2)[.paragraphStyle] as? NSParagraphStyle).headIndent)
            rowHeights.append(try XCTUnwrap(style(5)[.paragraphStyle] as? NSParagraphStyle).minimumLineHeight)
        }
        for values in [rowHeights, indents, headings] {
            XCTAssertEqual(values, values.sorted())
            XCTAssertLessThan(values[0], values[3])
        }
    }

    func testMenuChecksTheCurrentSize() throws {
        _ = NSApplication.shared
        let app = AppDelegate()
        NoteMarkdownTypography.setTextSize(16, defaults)
        let sizes = try XCTUnwrap(app.submenu(in: app.makeStatusMenu(), titled: "Text Size"))
        XCTAssertEqual(sizes.items.map(\.title), ["12", "14", "16", "18"])
        XCTAssertEqual(sizes.items.filter { $0.state == .on }.map(\.title), ["16"])
    }
}
