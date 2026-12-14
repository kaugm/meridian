import Darwin
import Foundation

/// One item in a project folder, as the file tree shows it.
public struct FileEntry: Hashable, Sendable {
    /// The last path component.
    public let name: String
    /// The path relative to the project root, with `/` separators. The root
    /// itself is "".
    public let path: String
    /// A folder, or a symlink to one (so it can be expanded).
    public let isDirectory: Bool
    /// A symbolic link (to a file or a folder).
    public let isSymlink: Bool
    /// A file's size in bytes, shown at the right of its row; for a symlink,
    /// the size of the file it points to. Nil for folders, and for entries
    /// whose size could not be read (a broken link).
    public let size: Int64?

    public init(name: String, path: String, isDirectory: Bool, isSymlink: Bool = false, size: Int64? = nil) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
    }

    /// Dotfiles. The app always shows them; `FileVisibility` can still hide them.
    public var isHidden: Bool { name.hasPrefix(".") }

    /// The path of the folder containing `path` ("" for top-level items).
    public static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// Joins a folder's relative path and a child name.
    public static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }
}

/// Lists one folder with each file's size, fast enough for a 10k-entry
/// directory (ARCHITECTURE §5: under 100 ms to first rows).
///
/// It uses `getattrlistbulk`, which returns name, type and size for many
/// entries per system call, so sizes cost about as much as a bare `readdir`
/// rather than a `stat` per file (ADR 0020). Only symlinks are `stat`ed, to
/// see what they point at. Volumes that don't support the call (some
/// network and FUSE file systems) fall back to `readdir` plus `stat`.
public enum DirectoryReader {
    /// Lists the folder at `relativePath` under `root`, sorted for display:
    /// folders first, then natural order (`file2` before `file10`).
    public static func list(root: URL, relativePath: String) throws -> [FileEntry] {
        let folder = relativePath.isEmpty ? root.path : root.path + "/" + relativePath
        var entries = try listInBulk(folder: folder, relativePath: relativePath)
            ?? listWithReaddir(folder: folder, relativePath: relativePath)
        entries.sort(by: displayOrder)
        return entries
    }

    /// Folders before files, then `NaturalOrder`.
    public static func displayOrder(_ a: FileEntry, _ b: FileEntry) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return NaturalOrder.compare(a.name, b.name) == .orderedAscending
    }

    // MARK: getattrlistbulk

    /// The attributes asked of each entry. The kernel packs them per entry
    /// in this order: length, the returned set, then (when returned) the
    /// error, the name reference, the object type and the file's data length.
    private static let attributes: attrlist = {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_OBJTYPE)
        list.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)
        return list
    }()

    /// Lists with `getattrlistbulk`, unsorted. Returns nil when the volume
    /// doesn't support the call, so the caller falls back to `readdir`.
    public static func listInBulk(folder: String, relativePath: String) throws -> [FileEntry]? {
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw readError(folder) }
        defer { close(fd) }

        var request = attributes
        // 64 KiB holds a few hundred entries per call.
        let capacity = 64 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        defer { buffer.deallocate() }

        var entries: [FileEntry] = []
        while true {
            let count = getattrlistbulk(fd, &request, buffer, capacity, 0)
            if count == 0 { break }
            if count < 0 {
                if entries.isEmpty && (errno == ENOTSUP || errno == EINVAL) { return nil }
                throw readError(folder)
            }
            var cursor = buffer
            for _ in 0..<count {
                let length = Int(cursor.loadUnaligned(as: UInt32.self))
                if let entry = entry(at: cursor, folder: folder, relativePath: relativePath) {
                    entries.append(entry)
                }
                cursor += length
            }
        }
        return entries
    }

    /// Decodes one packed entry, following the layout in `attributes`.
    private static func entry(at start: UnsafeMutableRawPointer, folder: String, relativePath: String) -> FileEntry? {
        var field = start + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size
        if returned.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0 {
            field += MemoryLayout<UInt32>.size
        }
        guard returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { return nil }
        let reference = field.loadUnaligned(as: attrreference_t.self)
        let name = String(cString: (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
        field += MemoryLayout<attrreference_t>.size
        if name == "." || name == ".." { return nil }

        var type: UInt32?
        if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            type = field.loadUnaligned(as: UInt32.self)
            field += MemoryLayout<UInt32>.size
        }
        let path = FileEntry.join(relativePath, name)
        switch type {
        case UInt32(VDIR.rawValue):
            return FileEntry(name: name, path: path, isDirectory: true)
        case UInt32(VREG.rawValue):
            var size: Int64?
            if returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH) != 0 {
                size = field.loadUnaligned(as: off_t.self)
            }
            return FileEntry(name: name, path: path, isDirectory: false, size: size)
        case UInt32(VLNK.rawValue):
            return statEntry(name: name, path: path, folder: folder, isSymlink: true)
        case nil:
            // The entry reported an error instead of its type: ask `stat`.
            return statEntry(name: name, path: path, folder: folder, isSymlink: false)
        default:
            // Sockets, pipes, devices: listed as files with no size.
            return FileEntry(name: name, path: path, isDirectory: false)
        }
    }

    // MARK: readdir fallback

    /// Lists with `readdir`, unsorted, `stat`ing each file for its size.
    /// Used where `getattrlistbulk` isn't supported; public for the tests
    /// and the file tree benchmark, which compare the two.
    public static func listWithReaddir(folder: String, relativePath: String) throws -> [FileEntry] {
        guard let dir = opendir(folder) else { throw readError(folder) }
        defer { closedir(dir) }

        var entries: [FileEntry] = []
        while let item = readdir(dir) {
            let (name, type) = withUnsafePointer(to: item.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(item.pointee.d_namlen) + 1) {
                    (String(cString: $0), item.pointee.d_type)
                }
            }
            if name == "." || name == ".." { continue }
            let path = FileEntry.join(relativePath, name)
            switch Int32(type) {
            case DT_DIR:
                entries.append(FileEntry(name: name, path: path, isDirectory: true))
            case DT_LNK:
                entries.append(statEntry(name: name, path: path, folder: folder, isSymlink: true))
            default:
                // Regular files, and DT_UNKNOWN on file systems that don't
                // fill d_type (network, FUSE).
                entries.append(statEntry(name: name, path: path, folder: folder, isSymlink: false))
            }
        }
        return entries
    }

    // MARK: Helpers

    /// An entry described by `stat`, which follows symlinks: a link to a
    /// folder can be expanded, a link to a file shows that file's size.
    private static func statEntry(name: String, path: String, folder: String, isSymlink: Bool) -> FileEntry {
        var info = stat()
        guard stat(folder + "/" + name, &info) == 0 else {
            return FileEntry(name: name, path: path, isDirectory: false, isSymlink: isSymlink)
        }
        let kind = info.st_mode & S_IFMT
        return FileEntry(name: name, path: path, isDirectory: kind == S_IFDIR, isSymlink: isSymlink,
                         size: kind == S_IFREG ? Int64(info.st_size) : nil)
    }

    /// The error for a folder that can't be read, carrying `errno`.
    private static func readError(_ folder: String) -> CocoaError {
        CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder,
                                                   NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
    }
}

/// Natural, case-insensitive name ordering, as Finder sorts: runs of digits
/// compare by value (`v2` < `v10`), letters ignore case, and exact ties fall
/// back to a case-sensitive comparison so the order is total.
///
/// Written on UTF-8 bytes rather than `localizedStandardCompare`, which is
/// locale-aware but about four times slower when sorting 10k names (13 ms
/// against 50 ms, ADR 0005).
/// Non-ASCII bytes compare by value, which keeps UTF-8 sequences in code
/// point order.
public enum NaturalOrder {
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        var a = a, b = b
        let result = a.withUTF8 { x in b.withUTF8 { y in compare(x, y) } }
        if result != .orderedSame { return result }
        return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
    }

    private static func compare(_ x: UnsafeBufferPointer<UInt8>, _ y: UnsafeBufferPointer<UInt8>) -> ComparisonResult {
        var i = 0, j = 0
        while i < x.count && j < y.count {
            let c = x[i], d = y[j]
            if isDigit(c) && isDigit(d) {
                // Compare the digit runs by value: skip leading zeros, then
                // the longer run is larger, else the first differing digit decides.
                var si = i; while si < x.count && x[si] == 0x30 { si += 1 }
                var sj = j; while sj < y.count && y[sj] == 0x30 { sj += 1 }
                var ei = si; while ei < x.count && isDigit(x[ei]) { ei += 1 }
                var ej = sj; while ej < y.count && isDigit(y[ej]) { ej += 1 }
                let lengthA = ei - si, lengthB = ej - sj
                if lengthA != lengthB { return lengthA < lengthB ? .orderedAscending : .orderedDescending }
                var k = 0
                while k < lengthA {
                    if x[si + k] != y[sj + k] { return x[si + k] < y[sj + k] ? .orderedAscending : .orderedDescending }
                    k += 1
                }
                i = ei
                j = ej
                continue
            }
            let lc = lower(c), ld = lower(d)
            if lc != ld { return lc < ld ? .orderedAscending : .orderedDescending }
            i += 1
            j += 1
        }
        if i < x.count { return .orderedDescending }
        if j < y.count { return .orderedAscending }
        return .orderedSame
    }

    @inline(__always) private static func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
    @inline(__always) private static func lower(_ c: UInt8) -> UInt8 { (c >= 0x41 && c <= 0x5A) ? c + 32 : c }
}
