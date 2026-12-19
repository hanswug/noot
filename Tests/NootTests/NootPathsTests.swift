import Foundation
import XCTest
@testable import Noot

/// A test run must never write into the real ~/Noot: no welcome note, no legacy migration.
final class NootPathsTests: XCTestCase {
    func testTestsUseATemporaryNotesFolder() {
        XCTAssertTrue(NootPaths.isTesting)
        let real = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Noot").standardizedFileURL
        XCTAssertNotEqual(NootPaths.classicNotesDirectory.standardizedFileURL, real)
        XCTAssertTrue(NootPaths.classicNotesDirectory.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertEqual(VaultContext.classicDirectory, NootPaths.classicNotesDirectory)
    }

    func testSwappingTheSharedStoreDoesNotBuildTheDefaultOne() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("noot-paths-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        NotesStore.shared = NotesStore(dir: folder, migrateLegacy: false)
        XCTAssertEqual(NotesStore.shared.dir, folder)
    }
}
