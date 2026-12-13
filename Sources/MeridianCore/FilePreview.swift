import Foundation

/// What a preview tab shows for a file: its text (possibly cut short), or
/// why there is none.
///
/// Previews are read-only and must open instantly on a single click, so
/// only the first `defaultLimit` bytes are read; "Open full file" reads the
/// rest. Binary files are detected the way git does it (a NUL byte in the
/// first 8000 bytes) and get a Quick Look button instead of garbage text.
public enum FilePreview: Equatable, Sendable {
    /// The file's text. `truncated` when only the first part was read.
    case text(String, truncated: Bool, fileSize: Int64)
    case binary(fileSize: Int64)
    /// The file could not be read; the message says why.
    case unreadable(String)

    /// How much a preview reads by default.
    public static let defaultLimit = 1_048_576
    /// The most "Open full file" reads; beyond this the text view itself
    /// struggles, and the editor's large-file mode (Phase 03) takes over.
    public static let fullLimit = 64 * 1_048_576
    /// How many leading bytes are checked for NUL.
    static let binarySniffLength = 8000

    /// Reads up to `limit` bytes of `url`.
    public static func load(_ url: URL, limit: Int = defaultLimit) -> FilePreview {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let data = try handle.read(upToCount: limit) ?? Data()
            return make(data, fileSize: max(size, Int64(data.count)), limit: limit)
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Classifies bytes already read (separate from `load` for tests).
    static func make(_ data: Data, fileSize: Int64, limit: Int) -> FilePreview {
        if data.prefix(binarySniffLength).contains(0) { return .binary(fileSize: fileSize) }
        let truncated = fileSize > Int64(data.count)
        var bytes = data
        if truncated, let lastNewline = bytes.lastIndex(of: 0x0A) {
            // End on a whole line, which also avoids a split UTF-8 character.
            bytes = bytes[..<bytes.index(after: lastNewline)]
        }
        return .text(String(decoding: bytes, as: UTF8.self), truncated: truncated, fileSize: fileSize)
    }
}

/// Creating, renaming and trashing files from the tree's context menu.
///
/// Each operation returns what its undo needs, and the store registers the
/// undo with the window's `UndoManager`. Names are validated first, so the
/// user gets a sentence rather than a Cocoa error code.
public enum FileOperations {
    /// Why a name can't be used.
    public enum NameProblem: Error, Equatable, Sendable {
        case empty
        case containsSlash
        case reserved
        case exists(String)

        public var message: String {
            switch self {
            case .empty: "Enter a name."
            case .containsSlash: "A name can’t contain “/”."
            case .reserved: "“.” and “..” can’t be used as names."
            case .exists(let name): "“\(name)” already exists here."
            }
        }
    }

    /// Checks `name` for a new item in `folder`.
    public static func validate(_ name: String, in folder: URL) -> NameProblem? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .empty }
        if trimmed.contains("/") || trimmed.contains(":") { return .containsSlash }
        if trimmed == "." || trimmed == ".." { return .reserved }
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent(trimmed).path) { return .exists(trimmed) }
        return nil
    }

    /// Creates an empty file and returns its URL.
    public static func createFile(named name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name.trimmingCharacters(in: .whitespaces))
        guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }

    /// Creates a folder and returns its URL.
    public static func createFolder(named name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name.trimmingCharacters(in: .whitespaces), isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Renames `url` within its folder and returns the new URL.
    public static func rename(_ url: URL, to name: String) throws -> URL {
        let target = url.deletingLastPathComponent().appendingPathComponent(name.trimmingCharacters(in: .whitespaces))
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Moves `url` to the Trash and returns where it went, for undo.
    public static func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    /// Moves an item back from the Trash (undo of `trash`).
    public static func restore(_ trashed: URL, to original: URL) throws {
        try FileManager.default.moveItem(at: trashed, to: original)
    }
}

/// Every file and folder path in a project, for the filter field, which
/// searches the whole project rather than only the folders expanded so far.
public struct FileIndex: Sendable {
    /// Relative paths of files.
    public let files: [String]
    /// Relative paths of folders (each file's ancestors, plus empty folders
    /// found by walking).
    public let folders: Set<String>

    /// The walk stops after this many entries outside a git repo, so a
    /// stray huge folder can't stall the filter.
    public static let walkLimit = 200_000

    public init(files: [String], folders: Set<String>) {
        self.files = files
        self.folders = folders
    }

    /// Builds the index from `git ls-files -z -co --exclude-standard` output,
    /// which is fast and already respects `.gitignore`.
    public init(gitOutput: String) {
        var files: [String] = []
        var folders = Set<String>()
        for item in gitOutput.split(separator: "\0") {
            let path = String(item)
            files.append(path)
            var parent = FileEntry.parent(of: path)
            while !parent.isEmpty, folders.insert(parent).inserted {
                parent = FileEntry.parent(of: parent)
            }
        }
        self.init(files: files, folders: folders)
    }

    /// The arguments for the git call `init(gitOutput:)` parses.
    public static let gitArguments = ["ls-files", "-z", "--cached", "--others", "--exclude-standard"]

    /// Walks `root` outside a git repo, skipping what `visibility` hides
    /// (ignored folders are not entered at all).
    public static func walk(root: URL, visibility: FileVisibility) -> FileIndex {
        var files: [String] = []
        var folders = Set<String>()
        var pending: [(String, Bool)] = [("", false)]
        var count = 0
        while let (folder, folderIgnored) = pending.popLast(), count < walkLimit {
            guard let entries = try? DirectoryReader.list(root: root, relativePath: folder) else { continue }
            for entry in entries {
                count += 1
                let ignored = visibility.isIgnored(entry, parentIgnored: folderIgnored)
                guard visibility.isVisible(entry, ignored: ignored) else { continue }
                if entry.isDirectory {
                    folders.insert(entry.path)
                    // Don't follow symlinked folders: they can loop.
                    if !entry.isSymlink { pending.append((entry.path, ignored)) }
                } else {
                    files.append(entry.path)
                }
            }
        }
        return FileIndex(files: files, folders: folders)
    }
}
