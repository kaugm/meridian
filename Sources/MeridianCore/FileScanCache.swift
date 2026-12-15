import Foundation

/// A file's size and modification date: enough to tell, without reading
/// it, whether a file checked before has changed since.
public struct FileSignature: Equatable, Sendable {
    public var size: Int
    public var modified: Date

    public init(size: Int, modified: Date) {
        self.size = size
        self.modified = modified
    }

    /// The signature of the file at `url`, or nil when it is missing, is a
    /// folder or can't be read.
    public static func of(_ url: URL) -> FileSignature? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              let modified = values.contentModificationDate
        else { return nil }
        return FileSignature(size: size, modified: modified)
    }
}

/// What a background check found for each file, kept with the file's
/// signature so the next check reads only the files that changed.
///
/// The project's problem scan uses it (Phase 13): the scan used to read
/// and parse every YAML and JSON file in the project after each change and
/// each time the app became active. With the cache, a save costs one
/// parse, and a scan over an unchanged project costs a `stat` per file.
public struct FileScanCache<Value: Sendable>: Sendable {
    private var entries: [String: (signature: FileSignature, value: Value)] = [:]

    public init() {}

    /// The value found when the file last had `signature`; nil when the
    /// file is new or has changed, and must be read again.
    public func value(for path: String, signature: FileSignature) -> Value? {
        guard let entry = entries[path], entry.signature == signature else { return nil }
        return entry.value
    }

    public mutating func store(_ value: Value, for path: String, signature: FileSignature) {
        entries[path] = (signature, value)
    }

    public mutating func remove(_ path: String) {
        entries[path] = nil
    }

    /// Forgets every file not in `paths` (deleted, or no longer checked).
    public mutating func keep(only paths: Set<String>) {
        entries = entries.filter { paths.contains($0.key) }
    }

    /// The cached files directly inside `folder` ("" is the root).
    public func paths(in folder: String) -> [String] {
        entries.keys.filter { FileEntry.parent(of: $0) == folder }
    }

    public var count: Int { entries.count }
}
