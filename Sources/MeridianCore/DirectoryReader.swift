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

    public init(name: String, path: String, isDirectory: Bool, isSymlink: Bool = false) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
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

/// Lists one folder, fast enough for a 10k-entry directory (ARCHITECTURE §5:
/// under 100 ms to first rows).
///
/// It uses `readdir` directly, whose `d_type` tells files from folders
/// without a `stat` per entry; only symlinks are `stat`ed, to see whether
/// they point at a folder. Listing 10k entries this way takes about 1 ms;
/// `FileManager` with resource values takes about 30 ms (ADR 0005).
public enum DirectoryReader {
    /// Lists the folder at `relativePath` under `root`, sorted for display:
    /// folders first, then natural order (`file2` before `file10`).
    public static func list(root: URL, relativePath: String) throws -> [FileEntry] {
        let folder = relativePath.isEmpty ? root.path : root.path + "/" + relativePath
        guard let dir = opendir(folder) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder,
                                                            NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
        }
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
                var info = stat()
                let isDir = stat(folder + "/" + name, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
                entries.append(FileEntry(name: name, path: path, isDirectory: isDir, isSymlink: true))
            case DT_UNKNOWN:
                // Some file systems (network, FUSE) don't fill d_type.
                var info = stat()
                let isDir = stat(folder + "/" + name, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
                entries.append(FileEntry(name: name, path: path, isDirectory: isDir))
            default:
                entries.append(FileEntry(name: name, path: path, isDirectory: false))
            }
        }
        entries.sort(by: displayOrder)
        return entries
    }

    /// Folders before files, then `NaturalOrder`.
    public static func displayOrder(_ a: FileEntry, _ b: FileEntry) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        return NaturalOrder.compare(a.name, b.name) == .orderedAscending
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
