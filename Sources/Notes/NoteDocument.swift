import Foundation

struct NoteID: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

struct NoteSummary: Identifiable, Sendable, Equatable {
    let id: NoteID
    let title: String
    /// Stands in for `title` for a unique or unnamed note; nil when the file name is the title.
    let firstLine: String?
    let modifiedAt: Date

    var displayTitle: String { firstLine ?? title }
}

struct NoteSearchResult: Identifiable, Sendable, Equatable {
    var id: NoteID { summary.id }
    let summary: NoteSummary
    let score: Int
}

struct NoteDocument: Sendable, Equatable {
    let id: NoteID
    let source: String
}

struct NoteEditorInput: Sendable, Equatable {
    let id: NoteID
    let source: String
    let epoch: Int
    /// Where the caret starts when this input is installed; nil keeps it where it was.
    var caret: Int? = nil
}
