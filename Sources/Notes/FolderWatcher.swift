import CoreServices
import Foundation

/// Tells when notes in a folder are added, changed or removed by anyone: Obsidian, iCloud, Finder.
/// Only the folder's own `.md` files count, so a vault root is not woken by all that goes on below it.
@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let folder: String
    private let onChange: @MainActor () -> Void

    init?(folder: URL, latency: TimeInterval = 0.3, onChange: @escaping @MainActor () -> Void) {
        // Events carry the real path, whatever symlinks or letter case the folder was given with.
        let canonical = try? folder.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        self.folder = canonical ?? folder.resolvingSymlinksInPath().path
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let flags = Array(UnsafeBufferPointer(start: flags, count: count))
            // The stream is scheduled on the main queue, and stopped there before `self` goes.
            MainActor.assumeIsolated {
                Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().received(paths, flags)
            }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [self.folder] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents))
        else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    /// Must be called before letting go of the watcher.
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        let dropped = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        let matters = zip(paths, flags).contains { path, flag in
            flag & dropped != 0 || Self.isNote(path, in: folder)
        }
        if matters { onChange() }
    }

    nonisolated static func isNote(_ path: String, in folder: String) -> Bool {
        let path = path as NSString
        return path.deletingLastPathComponent == folder && path.pathExtension.lowercased() == "md"
            && !path.lastPathComponent.hasPrefix(".")
    }
}
