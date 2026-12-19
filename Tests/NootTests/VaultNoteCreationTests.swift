import Foundation
import XCTest
@testable import Noot

@MainActor
final class VaultNoteCreationTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VaultNoteCreationTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore(names: [String]) -> NotesFeatureStore {
        let store = NotesFeatureStore(repository: NotesRepository(
            notesDirectory: directory,
            trashOperation: { try FileManager.default.removeItem(at: $0) }))
        let queue = NameQueue(names)
        store.noteFactory = {
            NewNote(title: queue.next(), source: "---\ntags: stream\n---\n# Log\n\n", caret: 22)
        }
        store.discardsUntouchedNotes = true
        return store
    }

    func testCreateWritesTemplateNameAndCaret() async throws {
        let store = makeStore(names: ["202612190745"])
        _ = await store.start()
        do { let created = await store.create(); XCTAssertTrue(created) }
        XCTAssertEqual(store.activeID?.rawValue, "202612190745.md")
        XCTAssertEqual(store.initialCaret, 22)
        let onDisk = try String(contentsOf: directory.appendingPathComponent("202612190745.md"), encoding: .utf8)
        XCTAssertEqual(onDisk, "---\ntags: stream\n---\n# Log\n\n")
        XCTAssertEqual(store.activeTitle, "Log")

        store.updateSource(onDisk + "x")
        XCTAssertNil(store.initialCaret)
    }

    func testUntouchedNoteIsDiscardedEditedNoteIsKept() async throws {
        let store = makeStore(names: ["a", "b", "c"])
        _ = await store.start()
        do { let created = await store.create(); XCTAssertTrue(created) }
        do { let created = await store.create(); XCTAssertTrue(created) } // "a" was never touched
        XCTAssertEqual(Set(store.summaries.map(\.id.rawValue)), ["b.md"])

        store.updateSource(store.source + "written")
        do { let created = await store.create(); XCTAssertTrue(created) }
        XCTAssertEqual(Set(store.summaries.map(\.id.rawValue)), ["b.md", "c.md"])
    }

    func testDiscardCanBeTurnedOff() async throws {
        let store = makeStore(names: ["a", "b"])
        store.discardsUntouchedNotes = false
        _ = await store.start()
        do { let created = await store.create(); XCTAssertTrue(created) }
        do { let created = await store.create(); XCTAssertTrue(created) }
        XCTAssertEqual(Set(store.summaries.map(\.id.rawValue)), ["a.md", "b.md"])
    }

    func testSameMinuteNamesDoNotCollide() async throws {
        let store = makeStore(names: ["202612190745", "202612190745"])
        store.discardsUntouchedNotes = false
        _ = await store.start()
        do { let created = await store.create(); XCTAssertTrue(created) }
        do { let created = await store.create(); XCTAssertTrue(created) }
        XCTAssertEqual(store.activeID?.rawValue, "202612190745 2.md")
    }
}

private final class NameQueue: @unchecked Sendable {
    private var names: [String]
    private let lock = NSLock()
    init(_ names: [String]) { self.names = names }
    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        return names.isEmpty ? "extra" : names.removeFirst()
    }
}
