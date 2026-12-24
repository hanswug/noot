import AppKit
import SwiftUI

/// Turns a parsed line into attributes; bullets keep their dot even when the caret reveals syntax.
@MainActor
enum NoteMarkdownStyler {
    typealias Attributes = [NSAttributedString.Key: Any]

    struct LineStyle {
        /// Set over the whole line, replacing whatever it carried.
        let base: Attributes
        /// Added on top of `base`, in order, so inner spans override outer ones.
        let runs: [(range: NSRange, attributes: Attributes)]
    }

    /// The literal editor's attributes, and the base every rendered line starts from.
    static let literal: Attributes = [
        .font: NoteMarkdownTypography.body,
        .foregroundColor: NSColor(Theme.Colors.noteText)
    ]

    private static let hidden: Attributes = [
        .font: NoteMarkdownTypography.hidden,
        .foregroundColor: NSColor.clear
    ]
    /// The frontmatter's lines: kept in the text, but with no height, ink or decoration.
    private static let hiddenFrontmatter: Attributes = [
        .font: NoteMarkdownTypography.hidden,
        .foregroundColor: NSColor.clear,
        .paragraphStyle: paragraph {
            $0.maximumLineHeight = 0.01
            $0.paragraphSpacing = 0
            $0.paragraphSpacingBefore = 0
        }
    ]
    private static let hiddenEmptyListMarker: Attributes = [
        .font: NoteMarkdownTypography.body,
        .foregroundColor: NSColor.clear
    ]

    private static let listSlot = NoteCheckboxGeometry.slot(
        bodyPointSize: NoteMarkdownTypography.body.pointSize)
    private static let quoteStep = Theme.Size.markdownQuoteBar + Theme.Spacing.lg
    private static let codeInset = Theme.Spacing.lg
    /// Space after each list item, kept when revealed so moving the caret never shifts the rows.
    private static let listItemSpacing = Theme.Spacing.md
    /// Only these get a `.link` attribute, and only these are opened when one is clicked.
    static let openableSchemes: Set<String> = ["http", "https", "mailto", "obsidian"]

    /// Colours the fragment draws with are resolved now, under the caller's drawing appearance.
    static func style(
        at index: Int, in markdown: NoteMarkdown, text: NSString, isRevealed: Bool
    ) -> LineStyle {
        // Properties are edited in the panel above the text; their YAML never shows here.
        if let frontmatter = markdown.frontmatter, frontmatter.contains(index) {
            return LineStyle(base: hiddenFrontmatter, runs: [])
        }
        let line = markdown.lines[index]
        var base = literal
        var runs: [(range: NSRange, attributes: Attributes)] = []
        let markerLook = isRevealed ? revealedMarker : hidden

        switch line.kind {
        case .blank:
            break
        case .paragraph:
            // A line that is only `![[picture.png]]` shows the picture; its source hides under it.
            if let embed = NoteEmbed.parse(line: text.substring(with: line.contentRange)),
                let image = VaultContext.shared.image(for: embed)
            {
                let lineHeight = NoteMarkdownTypography.body.ascender - NoteMarkdownTypography.body.descender
                base[.paragraphStyle] = paragraph {
                    $0.minimumLineHeight =
                        image.size.height + NoteBlockLayoutFragment.imageTopInset + Theme.Spacing.md + lineHeight
                    $0.paragraphSpacing = Theme.Spacing.xs
                }
                base[.noteBlockDecoration] = NoteBlockDecoration(
                    shape: .image(url: image.url, width: image.size.width, height: image.size.height),
                    fill: .clear, ink: .clear, bodyPointSize: NoteMarkdownTypography.body.pointSize)
                runs.append((line.contentRange, isRevealed ? revealedMarker : hiddenEmbedSource))
                return LineStyle(base: base, runs: runs)
            }
        case .heading(let level):
            base[.font] = NoteMarkdownTypography.heading(level)
            base[.paragraphStyle] = paragraph {
                $0.paragraphSpacingBefore =
                    index == 0 ? 0 : level <= 2 ? Theme.Spacing.xl : Theme.Spacing.md
                $0.paragraphSpacing = Theme.Spacing.xs
            }
            if let marker = line.markerRange { runs.append((marker, markerLook)) }
        case .bullet, .ordered, .task:
            let revealsMarker = isRevealed && line.kind != .bullet
            let isEmpty = line.contentRange.length == 0
            if let marker = line.markerRange {
                let listMarkerLook: Attributes =
                    revealsMarker
                    ? [.foregroundColor: color(Theme.Colors.textSecondary)]
                    : (isEmpty ? hiddenEmptyListMarker : hidden)
                runs.append((marker, listMarkerLook))
            }
            if case .task(checked: true) = line.kind {
                runs.append((line.contentRange, checkedTask))
            }
            let contentIndent = CGFloat(line.level + 1) * listSlot
            base[.paragraphStyle] =
                revealsMarker || isEmpty
                ? hanging(
                    line.markerRange, in: text, contentIndent: contentIndent, spacingAfter: listItemSpacing)
                : indented(by: contentIndent, spacingAfter: listItemSpacing)
            if !revealsMarker { base[.noteBlockDecoration] = listDecoration(line, text: text) }
        case .quote(let depth):
            if let marker = line.markerRange { runs.append((marker, markerLook)) }
            runs.append((line.contentRange, [.foregroundColor: color(Theme.Colors.textSecondary)]))
            guard !isRevealed else {
                base[.paragraphStyle] = hanging(
                    line.markerRange, in: text, contentIndent: CGFloat(depth) * quoteStep)
                break
            }
            base[.paragraphStyle] = indented(by: CGFloat(depth) * quoteStep)
            base[.noteBlockDecoration] = decoration(
                .quote(depth: depth), fill: Theme.Colors.border, ink: Theme.Colors.border)
        case .rule:
            guard !isRevealed else {
                base[.foregroundColor] = color(Theme.Colors.textTertiary)
                break
            }
            base[.foregroundColor] = NSColor.clear
            base[.noteBlockDecoration] = decoration(
                .rule, fill: Theme.Colors.separator, ink: Theme.Colors.separator)
        case .table:
            base[.font] = NoteMarkdownTypography.codeBlock
            base[.paragraphStyle] = tableRow
        case .fenceOpen, .fenceClose, .code:
            base[.font] = NoteMarkdownTypography.codeBlock
            base[.paragraphStyle] = codeParagraph
            if line.kind != .code {
                base[.foregroundColor] = isRevealed ? color(Theme.Colors.textTertiary) : NSColor.clear
            }
            base[.noteBlockDecoration] = decoration(
                .code(codeRow(index, markdown), language: language(line.kind)),
                fill: Theme.Colors.cardFill, ink: Theme.Colors.textTertiary)
        }

        let lineFont = base[.font] as? NSFont ?? NoteMarkdownTypography.body
        let inlines = markdown.inlines(of: line)
        runs += inlineRuns(inlines, lineFont: lineFont, text: text, isRevealed: isRevealed)
        if !line.kind.isFenced, line.kind != .table {
            runs += wikiLinkRuns(in: line.contentRange, text: text, skipping: inlines, isRevealed: isRevealed)
        }
        return LineStyle(base: base, runs: runs)
    }

    /// Clear but full-size, so the line keeps the height its revealed source needs.
    private static let hiddenEmbedSource: Attributes = [
        .font: NoteMarkdownTypography.body,
        .foregroundColor: NSColor.clear
    ]

    // MARK: - Wiki links

    private static let wikiLink = try! NSRegularExpression(pattern: #"(!?)\[\[([^\[\]|]+?)(\|[^\[\]]*)?\]\]"#)

    /// `[[Note]]` and `[[Note|alias]]` read as links that open in Obsidian; the brackets hide
    /// until the caret is on the line, as in Obsidian's live preview.
    private static func wikiLinkRuns(
        in content: NSRange, text: NSString, skipping inlines: [NoteMarkdown.Inline], isRevealed: Bool
    ) -> [(range: NSRange, attributes: Attributes)] {
        guard content.length >= 5, text.range(of: "[[", options: [], range: content).location != NSNotFound
        else { return [] }
        let code = inlines.filter { $0.kind == .code }.map(\.range)
        var runs: [(range: NSRange, attributes: Attributes)] = []
        for match in wikiLink.matches(in: text as String, range: content) {
            let whole = match.range
            guard match.range(at: 1).length == 0,
                !code.contains(where: { NSIntersectionRange($0, whole).length > 0 })
            else { continue }
            let target = match.range(at: 2)
            let alias = match.range(at: 3)
            let label = alias.location != NSNotFound
                ? NSRange(location: alias.location + 1, length: alias.length - 1) : target
            let name = text.substring(with: target).trimmingCharacters(in: .whitespaces)
            var look: Attributes = [.foregroundColor: NSColor.linkColor]
            if !isRevealed, let url = VaultContext.shared.obsidianURL(forLink: name) { look[.link] = url }
            runs.append((label, look))
            guard !isRevealed else { continue }
            let opening = NSRange(location: whole.location, length: label.location - whole.location)
            let closing = NSRange(location: NSMaxRange(label), length: NSMaxRange(whole) - NSMaxRange(label))
            runs.append((opening, hidden))
            runs.append((closing, hidden))
        }
        return runs
    }

    // MARK: - Inlines

    private static func inlineRuns(
        _ inlines: [NoteMarkdown.Inline], lineFont: NSFont, text: NSString, isRevealed: Bool
    ) -> [(range: NSRange, attributes: Attributes)] {
        var runs: [(range: NSRange, attributes: Attributes)] = []
        for (position, inline) in inlines.enumerated() {
            let font = spanFont(inlines[...position], lineFont: lineFont)
            var markerLook = isRevealed ? revealedMarker.merging([.font: font]) { $1 } : hidden
            switch inline.kind {
            case .strong, .emphasis, .strongEmphasis:
                runs.append((inline.contentRange, [.font: font]))
            case .strikethrough:
                runs.append((inline.contentRange, [.strikethroughStyle: NSUnderlineStyle.single.rawValue]))
            case .highlight(let highlight):
                runs.append((inline.contentRange, [.backgroundColor: color(Theme.Colors.highlight(highlight))]))
            case .code:
                let codeFont = NoteMarkdownTypography.inlineCode(matching: font)
                if isRevealed { markerLook[.font] = codeFont }
                let background = color(Theme.Colors.controlSurface)
                runs.append((inline.contentRange, [.font: codeFont, .backgroundColor: background]))
            case .link(let destination):
                runs.append((inline.contentRange, linkLook(URL(string: destination), isRevealed: isRevealed)))
            case .autolink:
                let url = URL(string: text.substring(with: inline.range))
                runs.append((inline.range, linkLook(url, isRevealed: isRevealed)))
            }
            runs += inline.markerRanges.map { ($0, markerLook) }
        }
        return runs
    }

    /// The span's font: the line font plus the traits of every emphasis span enclosing it.
    private static func spanFont(_ spans: ArraySlice<NoteMarkdown.Inline>, lineFont: NSFont) -> NSFont {
        guard let span = spans.last else { return lineFont }
        var traits: NSFontDescriptor.SymbolicTraits = []
        for outer in spans where NSIntersectionRange(outer.range, span.range) == span.range {
            switch outer.kind {
            case .strong: traits.insert(.bold)
            case .emphasis: traits.insert(.italic)
            case .strongEmphasis: traits.formUnion([.bold, .italic])
            default: break
            }
        }
        return traits.isEmpty ? lineFont : NoteMarkdownTypography.adding(traits, to: lineFont)
    }

    /// A revealed link is plain coloured text, so a click places the caret to edit its URL.
    private static func linkLook(_ url: URL?, isRevealed: Bool) -> Attributes {
        guard !isRevealed else { return [.foregroundColor: NSColor.linkColor] }
        guard let url, let scheme = url.scheme?.lowercased(), openableSchemes.contains(scheme) else {
            return [:]
        }
        return [.link: url]
    }

    // MARK: - Blocks

    private static var revealedMarker: Attributes {
        [.foregroundColor: color(Theme.Colors.textTertiary)]
    }

    private static var checkedTask: Attributes {
        [
            .foregroundColor: color(Theme.Colors.textSecondary),
            .strikethroughStyle: NSUnderlineStyle.single.rawValue
        ]
    }

    /// A wrapped table row hangs under its first line, so each row still reads as one.
    private static let tableRow: NSParagraphStyle = paragraph { $0.headIndent = Theme.Spacing.lg }

    private static let codeParagraph: NSParagraphStyle = paragraph {
        $0.firstLineHeadIndent = codeInset
        $0.headIndent = codeInset
        $0.tailIndent = -codeInset
    }

    private static func indented(by indent: CGFloat, spacingAfter: CGFloat = 0) -> NSParagraphStyle {
        paragraph {
            $0.firstLineHeadIndent = indent
            $0.headIndent = indent
            $0.paragraphSpacing = spacingAfter
        }
    }

    /// A revealed marker hangs left of the content, so text stays where the rendered line had it.
    private static func hanging(
        _ marker: NSRange?, in text: NSString, contentIndent: CGFloat, spacingAfter: CGFloat = 0
    ) -> NSParagraphStyle {
        let markerText = marker.map { text.substring(with: $0) as NSString }
        let width = markerText?.size(withAttributes: [.font: NoteMarkdownTypography.body]).width ?? 0
        return paragraph {
            $0.firstLineHeadIndent = max(0, contentIndent - width)
            $0.headIndent = contentIndent
            $0.paragraphSpacing = spacingAfter
        }
    }

    private static func paragraph(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        configure(style)
        return style
    }

    private static func listDecoration(_ line: NoteMarkdown.Line, text: NSString) -> NoteBlockDecoration {
        let shape: NoteBlockDecoration.Shape
        switch line.kind {
        case .task(let checked):
            shape = .task(level: line.level, checked: checked)
        case .ordered:
            let label = text.substring(with: line.markerRange ?? line.contentRange)
                .trimmingCharacters(in: .whitespaces)
            shape = .ordered(level: line.level, label: label)
        default:
            shape = .bullet(level: line.level)
        }
        return decoration(shape, fill: Theme.Colors.textSecondary, ink: Theme.Colors.textSecondary)
    }

    private static func codeRow(_ index: Int, _ markdown: NoteMarkdown) -> NoteBlockDecoration.Shape.CodeRow {
        let blocks = markdown.fenceBlocks
        var low = 0
        var high = blocks.count
        while low < high {
            let middle = (low + high) / 2
            if blocks[middle].upperBound < index { low = middle + 1 } else { high = middle }
        }
        guard low < blocks.count, blocks[low].contains(index) else { return .middle }
        let block = blocks[low]
        switch index {
        case block.lowerBound where block.lowerBound == block.upperBound: return .single
        case block.lowerBound: return .top
        case block.upperBound: return .bottom
        default: return .middle
        }
    }

    private static func language(_ kind: NoteMarkdown.Line.Kind) -> String? {
        guard case .fenceOpen(let language) = kind else { return nil }
        return language
    }

    private static func decoration(
        _ shape: NoteBlockDecoration.Shape, fill: Color, ink: Color
    ) -> NoteBlockDecoration {
        NoteBlockDecoration(
            shape: shape, fill: color(fill), ink: color(ink),
            bodyPointSize: NoteMarkdownTypography.body.pointSize)
    }

    /// Pins a dynamic token to the current drawing appearance; the fragment cannot resolve one.
    private static func color(_ token: Color) -> NSColor {
        if let resolved = resolved[token] { return resolved }
        let pinned = NSColor(cgColor: NSColor(token).cgColor) ?? NSColor(token)
        resolved[token] = pinned
        return pinned
    }

    /// Pinned colours belong to one appearance, so a change to it has to drop them.
    static func invalidateColors() {
        resolved.removeAll(keepingCapacity: true)
    }

    private static var resolved: [Color: NSColor] = [:]
}
