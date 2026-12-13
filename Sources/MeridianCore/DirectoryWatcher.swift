import CoreServices
import Foundation

/// One FSEvents stream for a whole project folder (ARCHITECTURE §3, File
/// watching): it reports which directories changed, in batches.
///
/// FSEvents is the right tool at monorepo scale: one stream covers every
/// subfolder with no file descriptor per directory, and the kernel coalesces
/// bursts (a `git checkout` touching thousands of files arrives as a few
/// batches). The stream's latency is the debounce: events within 150 ms of
/// the first one are delivered together.
///
/// Events are per *directory* (no file-level flag): the file tree only needs
/// to know which loaded folders to list again.
public final class DirectoryWatcher: @unchecked Sendable {
    /// One delivery: the directories whose contents changed, relative to the
    /// watched root ("" is the root itself).
    public struct Batch: Equatable, Sendable {
        /// Directories that changed directly.
        public var directories: Set<String>
        /// Directories whose whole subtree must be rescanned, because events
        /// were dropped or coalesced by the system.
        public var subtrees: Set<String>

        public init(directories: Set<String> = [], subtrees: Set<String> = []) {
            self.directories = directories
            self.subtrees = subtrees
        }

        public var isEmpty: Bool { directories.isEmpty && subtrees.isEmpty }
    }

    /// The coalescing window.
    public static let latency: TimeInterval = 0.15

    private let root: String
    private let handler: @Sendable (Batch) -> Void
    private let queue = DispatchQueue(label: "dev.meridian.directory-watcher", qos: .utility)
    private var stream: FSEventStreamRef?

    /// Starts watching `root` (a canonical absolute path). `handler` runs on
    /// a background queue.
    public init?(root: String, handler: @escaping @Sendable (Batch) -> Void) {
        self.root = root
        self.handler = handler

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = unsafeBitCast(paths, to: NSArray.self)
            var events: [(String, FSEventStreamEventFlags)] = []
            for index in 0..<count {
                if let path = array[index] as? String { events.append((path, flags[index])) }
            }
            watcher.deliver(events)
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        ) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit { stop() }

    /// Stops the stream. Safe to call more than once.
    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func deliver(_ events: [(String, FSEventStreamEventFlags)]) {
        let batch = Self.batch(from: events, root: root)
        if !batch.isEmpty { handler(batch) }
    }

    // MARK: Mapping

    /// Turns raw FSEvents paths into relative directories, dropping
    /// anything inside `.git` (git touches it constantly; the tree hides it)
    /// and anything outside the root. A change to the root itself (moved or
    /// deleted, `WatchRoot`) rescans everything.
    static func batch(from events: [(String, FSEventStreamEventFlags)], root: String) -> Batch {
        var batch = Batch()
        let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        let rootChanged = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
        for (rawPath, flags) in events {
            if flags & rootChanged != 0 {
                batch.subtrees.insert("")
                continue
            }
            guard let relative = relativePath(of: rawPath, root: root) else { continue }
            if relative == ".git" || relative.hasPrefix(".git/") { continue }
            if flags & mustScan != 0 {
                batch.subtrees.insert(relative)
            } else {
                batch.directories.insert(relative)
            }
        }
        return batch
    }

    /// `path` relative to `root`, or nil if it is outside. FSEvents paths may
    /// carry a trailing slash and are not symlink-resolved, so `/private`
    /// prefixes are tolerated both ways.
    static func relativePath(of path: String, root: String) -> String? {
        var path = path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        for candidate in [path, "/private" + path, path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path] {
            if candidate == root { return "" }
            if candidate.hasPrefix(root + "/") { return String(candidate.dropFirst(root.count + 1)) }
        }
        return nil
    }
}
