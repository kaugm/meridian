import CryptoKit
import Foundation

/// Unsaved editor text kept in `Application Support/Meridian/recovery/`, so a
/// crash or a killed app loses nothing (ARCHITECTURE §3, Persistence).
///
/// Per dirty buffer, a raw UTF-8 text file and a small JSON file beside it
/// (path, date, baseline), grouped in a folder per project (keyed like
/// `ProjectStateStore`). Snapshots are written while a buffer is dirty,
/// removed when it is saved or closed without saving, and offered for
/// restore the next time the project opens.
///
/// The text stays out of the JSON: encoding a 50 MB buffer made an escaped
/// copy and then the data, about 180 MB at peak, for every snapshot
/// (Phase 13). Snapshots from before that, with the text inside the JSON,
/// still load.
public struct RecoveryStore: Sendable {
    /// One recovered buffer.
    public struct Snapshot: Codable, Equatable, Sendable {
        /// The file's absolute path.
        public let path: String
        /// The unsaved text, with `\n` line endings.
        public let text: String
        /// When the snapshot was taken.
        public let date: Date
        /// The fingerprint of the file the edits were based on, so restore
        /// can tell whether the file changed on disk since.
        public let baseSize: Int?
        public let baseHash: Int?

        public init(path: String, text: String, date: Date = Date(), base: TextFile.Fingerprint?) {
            self.path = path
            self.text = text
            self.date = date
            self.baseSize = base?.size
            self.baseHash = base?.hash
        }

        /// The fingerprint the edits started from.
        public var base: TextFile.Fingerprint? {
            guard let baseSize, let baseHash else { return nil }
            return TextFile.Fingerprint(size: baseSize, hash: baseHash)
        }
    }

    /// The recovery folder for all projects.
    public let directory: URL

    public init(directory: URL = AppPaths.recoveryDirectory) {
        self.directory = directory
    }

    // MARK: Paths

    private func folder(forProject project: String) -> URL {
        directory.appendingPathComponent(ProjectStateStore.key(for: project), isDirectory: true)
    }

    private func url(forProject project: String, file: String) -> URL {
        let digest = SHA256.hash(data: Data(file.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder(forProject: project).appendingPathComponent(digest + ".json")
    }

    /// The text file that goes with the snapshot file at `url`.
    private static func textURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("txt")
    }

    /// What the JSON file holds: everything but the text. `text` is only
    /// in snapshots written before the text got its own file.
    private struct Record: Codable {
        let path: String
        let date: Date
        let baseSize: Int?
        let baseHash: Int?
        var text: String?
    }

    // MARK: Operations

    /// Writes (or replaces) the snapshot for `snapshot.path`.
    public func save(_ snapshot: Snapshot, project: String) throws {
        let folder = folder(forProject: project)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = url(forProject: project, file: snapshot.path)
        // Text first: a crash between the two writes leaves the old record
        // with newer text, never a record without its text.
        try Data(snapshot.text.utf8).write(to: Self.textURL(for: url), options: .atomic)
        let record = Record(path: snapshot.path, date: snapshot.date,
                            baseSize: snapshot.baseSize, baseHash: snapshot.baseHash)
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }

    /// Removes the snapshot for `file`, if any.
    public func remove(file: String, project: String) {
        let url = url(forProject: project, file: file)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: Self.textURL(for: url))
    }

    /// Every snapshot for `project`, oldest first. Unreadable files are skipped.
    public func snapshots(project: String) -> [Snapshot] {
        let folder = folder(forProject: project)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap(Self.load)
            .sorted { $0.date < $1.date }
    }

    /// Removes every snapshot for `project`.
    /// Reads one snapshot: the record, then its text file (or the text in
    /// an older record).
    private static func load(_ url: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              let text = record.text ?? (try? Data(contentsOf: textURL(for: url))).map({ String(decoding: $0, as: UTF8.self) })
        else { return nil }
        let base = record.baseSize.flatMap { size in record.baseHash.map { TextFile.Fingerprint(size: size, hash: $0) } }
        return Snapshot(path: record.path, text: text, date: record.date, base: base)
    }

    public func removeAll(project: String) {
        try? FileManager.default.removeItem(at: folder(forProject: project))
    }
}

extension TextFile.Fingerprint {
    /// Rebuilds a stored fingerprint.
    public init(size: Int, hash: Int) {
        self.size = size
        self.hash = hash
    }
}
