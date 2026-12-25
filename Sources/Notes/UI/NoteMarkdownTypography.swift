import AppKit

extension Notification.Name {
    /// The note text got another size, so every open editor restyles.
    static let nootTextSizeChanged = Notification.Name("noot.textSizeChanged")
}

/// The editor's `NSFont`s, all following one text size chosen in the settings menu.
@MainActor
enum NoteMarkdownTypography {
    static let textSizes = [12, 14, 16, 18]
    static let defaultTextSize = 14
    private static let textSizeKey = "noteTextSize"

    /// Built once per size: every styled line asks for these.
    private struct Fonts {
        let body, heading1, heading2, heading3, inlineCode, codeBlock, tableCell, tableHeader: NSFont

        init(size: CGFloat) {
            // The system text styles' own proportions: 26, 22 and 17 over 15.
            func heading(_ ratio: CGFloat) -> CGFloat { (size * ratio).rounded() }
            body = .systemFont(ofSize: size)
            heading1 = .systemFont(ofSize: heading(26 / 15), weight: .bold)
            heading2 = .systemFont(ofSize: heading(22 / 15), weight: .bold)
            heading3 = .systemFont(ofSize: heading(17 / 15), weight: .semibold)
            inlineCode = .monospacedSystemFont(ofSize: size, weight: .regular)
            codeBlock = .monospacedSystemFont(ofSize: size - 1, weight: .regular)
            // A step down from the text, so more of a table fits a small window.
            tableCell = .systemFont(ofSize: size - 1)
            tableHeader = .systemFont(ofSize: size - 1, weight: .semibold)
        }
    }

    private(set) static var textSize = savedTextSize()
    private static var fonts = Fonts(size: CGFloat(textSize))

    static func savedTextSize(_ defaults: UserDefaults = .standard) -> Int {
        let saved = defaults.integer(forKey: textSizeKey)
        return textSizes.contains(saved) ? saved : defaultTextSize
    }

    static func setTextSize(_ size: Int, _ defaults: UserDefaults = .standard) {
        guard textSizes.contains(size) else { return }
        defaults.set(size, forKey: textSizeKey)
        guard size != textSize else { return }
        textSize = size
        fonts = Fonts(size: CGFloat(size))
        NotificationCenter.default.post(name: .nootTextSizeChanged, object: nil)
    }

    static var body: NSFont { fonts.body }
    static var heading1: NSFont { fonts.heading1 }
    static var heading2: NSFont { fonts.heading2 }
    static var heading3: NSFont { fonts.heading3 }
    static var inlineCode: NSFont { fonts.inlineCode }
    static var codeBlock: NSFont { fonts.codeBlock }
    static var tableCell: NSFont { fonts.tableCell }
    static var tableHeader: NSFont { fonts.tableHeader }
    /// Small enough that a hidden marker leaves no visible gap, while staying a real glyph run.
    static let hidden = NSFont.systemFont(ofSize: 0.01)

    /// Levels 4 to 6 share the third heading's style.
    static func heading(_ level: Int) -> NSFont {
        switch level {
        case 1: heading1
        case 2: heading2
        default: heading3
        }
    }

    static func adding(_ traits: NSFontDescriptor.SymbolicTraits, to font: NSFont) -> NSFont {
        let current = font.fontDescriptor.symbolicTraits
        let descriptor = font.fontDescriptor.withSymbolicTraits(current.union(traits))
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    static func inlineCode(matching font: NSFont) -> NSFont {
        font.pointSize == body.pointSize
            ? inlineCode : NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
    }
}
