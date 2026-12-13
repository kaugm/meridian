import Foundation

/// Watches one file and calls back when it changes, ported from vtx's
/// `MarkdownPane`.
///
/// The project-wide `DirectoryWatcher` (FSEvents) tells the file tree which
/// folders changed; this is the per-file companion for open buffers (Phase
/// 03), which must notice when a file they show is rewritten on disk. It
/// survives atomic saves: when the watched name is deleted or renamed it
/// re-opens the new file at that path, or, while there is none, watches the
/// folder until the file reappears.
///
/// Attribute changes are not reported: reading a file updates its access
/// time, so a watcher that reads on every change would wake itself up
/// forever (measured in the Phase 03 editor benchmark).
@MainActor
public final class FileWatcher {
    private let path: String
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?
    /// The folder's watch, only while the file is missing.
    private var folderSource: DispatchSourceFileSystemObject?
    private var stopped = false

    /// Starts watching `path`; `onChange` runs on the main queue.
    public init(path: String, onChange: @escaping @MainActor () -> Void) {
        self.path = path
        self.onChange = onChange
        if !watch() { waitForFile() }
    }

    isolated deinit { stop() }

    /// Stops watching. Safe to call more than once.
    public func stop() {
        stopped = true
        folderSource?.cancel()
        folderSource = nil
        source?.cancel()
        source = nil
    }

    @discardableResult
    private func watch() -> Bool {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            MainActor.assumeIsolated {
                guard let self, let src, !self.stopped else { return }
                if !src.data.isDisjoint(with: [.delete, .rename, .revoke]) {
                    // The name now points at a different file (or none).
                    src.cancel()
                    self.source = nil
                    if !self.watch() { self.waitForFile() }
                }
                self.onChange()
            }
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        return true
    }

    /// Watches the file's folder until the file shows up in it, then
    /// watches the file. Gives up quietly if the folder doesn't exist.
    private func waitForFile() {
        guard folderSource == nil, !stopped else { return }
        let fd = open((path as NSString).deletingLastPathComponent, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.stopped, self.watch() else { return }
                self.folderSource?.cancel()
                self.folderSource = nil
                self.onChange()
            }
        }
        src.setCancelHandler { close(fd) }
        folderSource = src
        src.resume()
    }
}
