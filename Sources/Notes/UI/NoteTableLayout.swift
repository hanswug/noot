import AppKit

/// One drawn row of a table: its cells' text, and the columns every row of the table shares.
final class NoteTableRow: Sendable, Hashable {
    /// Attributed strings are immutable here, which is all Sendable needs.
    struct Cell: @unchecked Sendable, Equatable {
        let text: NSAttributedString
        /// The cell's source, from the start of its line; nil for one the row leaves out.
        let source: NSRange?
    }

    static let padding = CGSize(width: 9, height: 5)
    static let gap: CGFloat = 6

    let cells: [Cell]
    let widths: [CGFloat]
    /// The row itself, without the gap that keeps the table off its neighbours.
    let height: CGFloat
    let isHeader: Bool
    let isLast: Bool

    init(cells: [Cell], widths: [CGFloat], height: CGFloat, isHeader: Bool, isLast: Bool) {
        self.cells = cells
        self.widths = widths
        self.height = height
        self.isHeader = isHeader
        self.isLast = isLast
    }

    var topGap: CGFloat { isHeader ? Self.gap : 0 }
    var lineHeight: CGFloat { topGap + height + (isLast ? Self.gap : 0) }

    static func == (lhs: NoteTableRow, rhs: NoteTableRow) -> Bool {
        lhs.cells == rhs.cells && lhs.widths == rhs.widths && lhs.height == rhs.height
            && lhs.isHeader == rhs.isHeader && lhs.isLast == rhs.isLast
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(widths)
        hasher.combine(height)
        hasher.combine(cells.map(\.text.string))
    }

    /// Each cell's text area, from the top left of the line.
    func textRect(_ column: Int) -> CGRect {
        CGRect(
            x: widths[..<column].reduce(0, +) + Self.padding.width, y: topGap + Self.padding.height,
            width: widths[column] - Self.padding.width * 2, height: height - Self.padding.height * 2)
    }

    /// The column under a point; past the table's edge, the nearest one.
    func column(at x: CGFloat) -> Int {
        var edge: CGFloat = 0
        for (index, width) in widths.enumerated() {
            edge += width
            if x < edge { return index }
        }
        return max(0, widths.count - 1)
    }

    /// The link drawn under a point, if any.
    func link(at point: CGPoint) -> URL? {
        guard !cells.isEmpty, point.x >= 0, point.x <= widths.reduce(0, +) else { return nil }
        let column = column(at: point.x)
        let rect = textRect(column)
        let storage = NSTextStorage(attributedString: cells[column].text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: rect.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        guard layout.numberOfGlyphs > 0 else { return nil }
        let glyph = layout.glyphIndex(for: local, in: container)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local)
        else { return nil }
        return storage.attribute(.link, at: layout.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    @MainActor
    func draw(at origin: CGPoint, border: NSColor, headerFill: NSColor, in context: CGContext) {
        let width = widths.reduce(0, +)
        let left = origin.x.rounded()
        let top = (origin.y + topGap).rounded()
        let bottom = (origin.y + topGap + height).rounded()
        if isHeader {
            context.setFillColor(headerFill.cgColor)
            context.fill(CGRect(x: left, y: top, width: width, height: bottom - top))
        }
        context.setFillColor(border.cgColor)
        let line = Theme.Size.hairline
        if isHeader { context.fill(CGRect(x: left, y: top, width: width, height: line)) }
        context.fill(CGRect(x: left, y: bottom - line, width: width, height: line))
        var x = left
        for edge in [0] + widths {
            x += edge
            // The last line sits inside the width, so a full-width table is not clipped.
            context.fill(CGRect(x: min(x, left + width - line).rounded(), y: top, width: line, height: bottom - top))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for (column, cell) in cells.enumerated() {
            cell.text.draw(
                with: textRect(column).offsetBy(dx: origin.x, dy: origin.y),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Sizes a table's columns to the window, as a browser does: each as wide as its text if they all
/// fit, else shared out so no column is narrower than its longest word while there is room.
@MainActor
enum NoteTableLayout {
    /// A long URL or code span wraps rather than claiming the whole window.
    private static let widestWord: CGFloat = 110

    static func rows(
        cells: [[NoteTableRow.Cell]], columns: Int, width available: CGFloat
    ) -> [NoteTableRow] {
        guard columns > 0 else { return [] }
        let padding = NoteTableRow.padding
        var natural = [CGFloat](repeating: 0, count: columns)
        var minimum = natural
        for row in cells {
            for (column, cell) in row.enumerated() {
                natural[column] = max(natural[column], ceil(size(cell.text, width: .greatestFiniteMagnitude).width))
                minimum[column] = max(minimum[column], min(widestWord, ceil(longestWord(cell.text))))
            }
        }
        // The extra point keeps rounding from wrapping text that exactly fits.
        natural = natural.map { max($0, 12) + padding.width * 2 + 1 }
        minimum = zip(minimum, natural).map { min(max($0, 12) + padding.width * 2 + 1, $1) }
        let widths = columnWidths(natural: natural, minimum: minimum, available: available)
        return cells.enumerated().map { index, row in
            let tallest = row.enumerated().map { column, cell in
                size(cell.text, width: widths[column] - padding.width * 2).height
            }.max() ?? 0
            let oneLine = ceil(NoteMarkdownTypography.tableCell.boundingRectForFont.height)
            return NoteTableRow(
                cells: row, widths: widths, height: ceil(max(tallest, min(oneLine, 18))) + padding.height * 2,
                isHeader: index == 0, isLast: index == cells.count - 1)
        }
    }

    static func columnWidths(natural: [CGFloat], minimum: [CGFloat], available: CGFloat) -> [CGFloat] {
        let wanted = natural.reduce(0, +)
        guard wanted > available else { return natural }
        let needed = minimum.reduce(0, +)
        guard needed < available else {
            return minimum.map { ($0 * available / needed).rounded(.down) }
        }
        let share = (available - needed) / (wanted - needed)
        return zip(natural, minimum).map { ($1 + ($0 - $1) * share).rounded(.down) }
    }

    private static func size(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        text.boundingRect(
            with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]).size
    }

    private static func longestWord(_ text: NSAttributedString) -> CGFloat {
        let string = text.string as NSString
        var longest: CGFloat = 0
        var start = 0
        while start < string.length {
            let space = string.rangeOfCharacter(
                from: .whitespacesAndNewlines, range: NSRange(start..<string.length))
            let end = space.location == NSNotFound ? string.length : space.location
            if end > start {
                longest = max(longest, text.attributedSubstring(from: NSRange(start..<end)).size().width)
            }
            start = max(end + 1, start + 1)
        }
        return longest
    }
}
