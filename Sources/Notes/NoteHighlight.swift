import Foundation

/// Obsidian's highlight colours. `==text==` is the default; a coloured one starts with a circle,
/// as in `==🔴text==`, which is what Obsidian 1.16 writes and reads.
enum NoteHighlight: String, Sendable, CaseIterable {
    case plain, red, orange, yellow, green, blue, purple

    var title: String { self == .plain ? "Default" : rawValue.capitalized }

    /// What follows the opening `==`.
    var marker: String {
        switch self {
        case .plain: ""
        case .red: "🔴"
        case .orange: "🟠"
        case .yellow: "🟡"
        case .green: "🟢"
        case .blue: "🔵"
        case .purple: "🟣"
        }
    }

    /// Obsidian reads the squares as well as the circles it writes. All are one surrogate pair.
    private static let byMarker: [String: NoteHighlight] = [
        "🔴": .red, "🟥": .red, "🟠": .orange, "🟧": .orange, "🟡": .yellow, "🟨": .yellow,
        "🟢": .green, "🟩": .green, "🔵": .blue, "🟦": .blue, "🟣": .purple, "🟪": .purple
    ]

    /// The colour written at the start of a highlight's text, and its length in UTF-16 units.
    static func read(_ units: ArraySlice<UInt16>) -> (color: NoteHighlight, length: Int) {
        let pair = units.prefix(2)
        guard pair.count == 2, let color = byMarker[String(decoding: pair, as: UTF16.self)]
        else { return (.plain, 0) }
        return (color, 2)
    }
}
