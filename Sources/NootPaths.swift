import Foundation

/// Where Noot keeps notes outside a vault, in one place so tests can never reach the real ones.
enum NootPaths {
    /// True inside a test run: XCTest is only ever loaded by the test runner, never by the app.
    static let isTesting = NSClassFromString("XCTestCase") != nil

    /// `~/Noot`: directly in $HOME, outside TCC's protected folders, so no permission prompts.
    /// In a test run, a folder of its own in the temporary directory instead: building a store or
    /// a notes window must never write a welcome note into, or migrate files to, the real one.
    static let classicNotesDirectory: URL = {
        if isTesting {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("noot-tests-\(ProcessInfo.processInfo.processIdentifier)-home", isDirectory: true)
                .appendingPathComponent("Noot", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Noot", isDirectory: true)
    }()
}
