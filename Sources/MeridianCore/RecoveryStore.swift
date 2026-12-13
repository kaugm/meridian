import CryptoKit
import Foundation

/// Unsaved editor text kept in `Application Support/Meridian/recovery/`, so a
/// crash or a killed app loses nothing (ARCHITECTURE §3, Persistence).
///
/// One JSON file per dirty buffer, grouped in a folder per project (keyed
/// like `ProjectStateStore`). Snapshots are written while a buffer is
/// dirty, removed when it is saved or closed without saving, and offered
/// for restore the next time the project opens.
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

    // MARK: Operations

    /// Writes (or replaces) the snapshot for `snapshot.path`.
    public func save(_ snapshot: Snapshot, project: String) throws {
        let folder = folder(forProject: project)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url(forProject: project, file: snapshot.path), options: .atomic)
    }

    /// Removes the snapshot for `file`, if any.
    public func remove(file: String, project: String) {
        try? FileManager.default.removeItem(at: url(forProject: project, file: file))
    }

    /// Every snapshot for `project`, oldest first. Unreadable files are skipped.
    public func snapshots(project: String) -> [Snapshot] {
        let folder = folder(forProject: project)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date < $1.date }
    }

    /// Removes every snapshot for `project`.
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
