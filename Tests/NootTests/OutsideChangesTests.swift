import Foundation
import XCTest
@testable import Noot

/// Notes added, edited, renamed and removed by something other than Noot.
@MainActor
final class OutsideChangesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func write(_ name: String, _ text: String, age: TimeInterval = 0) throws {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
    }

    private func read(_ name: String) -> String? {
        try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    private func startedStore() async -> NotesFeatureStore {
        let store = NotesFeatureStore(repository: NotesRepository(
            notesDirectory: folder, trashOperation: { try FileManager.default.removeItem(at: $0) }))
        _ = await store.start()
        return store
    }

    func testNewNoteIsListedAndTheOpenOneStays() async throws {
        try write("a.md", "first", age: 60)
        let store = await startedStore()
        let epoch = store.editorEpoch
        try write("202612271200.md", "from the phone")
        await store.refreshFromDisk()
        XCTAssertEqual(store.summaries.map(\.id.rawValue), ["202612271200.md", "a.md"])
        XCTAssertEqual(store.summaries.first?.displayTitle, "from the phone")
        XCTAssertEqual(store.activeID?.rawValue, "a.md")
        XCTAssertEqual(store.editorEpoch, epoch, "the editor is not reinstalled, so caret and undo stay")
    }

    func testOpenNoteTakesOutsideEdit() async throws {
        try write("a.md", "old", age: 60)
        let store = await startedStore()
        try write("a.md", "old and new")
        await store.refreshFromDisk()
        XCTAssertEqual(store.source, "old and new")
        XCTAssertFalse(store.isDirty)
    }

    func testTypingSurvivesARefresh() async throws {
        try write("a.md", "old", age: 60)
        let store = await startedStore()
        store.updateSource("old, typed")
        try write("b.md", "other")
        await store.refreshFromDisk()
        XCTAssertEqual(store.source, "old, typed")
        XCTAssertEqual(read("a.md"), "old, typed")
        XCTAssertEqual(store.summaries.count, 2)
    }

    func testFollowsARenameAndLeavesARemovedNote() async throws {
        try write("a.md", "same text", age: 60)
        try write("b.md", "other", age: 120)
        let store = await startedStore()
        let epoch = store.editorEpoch
        try FileManager.default.moveItem(at: folder.appendingPathComponent("a.md"), to: folder.appendingPathComponent("c.md"))
        await store.refreshFromDisk()
        XCTAssertEqual(store.activeID?.rawValue, "c.md")
        XCTAssertEqual(store.editorEpoch, epoch)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("c.md"))
        await store.refreshFromDisk()
        XCTAssertEqual(store.activeID?.rawValue, "b.md")
        XCTAssertEqual(store.source, "other")
    }

    func testRefreshDuringOwnRenameKeepsTheNote() async throws {
        try write("a.md", "mine", age: 60)
        try write("b.md", "newer")
        let store = await startedStore()
        _ = await store.select(NoteID(rawValue: "a.md"))
        for round in 0..<20 {
            async let refresh: Void = store.refreshFromDisk()
            let renamed = await store.rename(store.activeID!, to: "mine \(round)")
            await refresh
            XCTAssertEqual(store.activeID, renamed)
            XCTAssertEqual(store.source, "mine")
        }
    }

    /// iCloud lists a file before its text is there, and keeps the date it had on the phone.
    func testTitleArrivesWithTheText() async throws {
        let store = await startedStore()
        let date = Date(timeIntervalSinceNow: -30)
        let url = folder.appendingPathComponent("n.md")
        for text in ["", "the text"] {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            await store.refreshFromDisk()
        }
        XCTAssertEqual(store.summaries.first?.displayTitle, "the text")
    }

    func testWatcherSeesNotesButNotTheRest() async throws {
        let quiet = expectation(description: "no event for other files")
        quiet.isInverted = true
        let first = try XCTUnwrap(FolderWatcher(folder: folder, latency: 0.05) { quiet.fulfill() })
        let sub = folder.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try "x".write(to: sub.appendingPathComponent("deep.md"), atomically: true, encoding: .utf8)
        try "x".write(to: folder.appendingPathComponent("x.png"), atomically: true, encoding: .utf8)
        await fulfillment(of: [quiet], timeout: 1)
        first.stop()

        let seen = expectation(description: "event for a note")
        seen.assertForOverFulfill = false
        let second = try XCTUnwrap(FolderWatcher(folder: folder, latency: 0.05) { seen.fulfill() })
        try write("new.md", "hi")
        await fulfillment(of: [seen], timeout: 5)
        second.stop()
    }
}
