import Foundation
import Testing
@testable import MeridianCore

/// A scratch folder removed when the test ends.
private struct Scratch: ~Copyable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("meridian-tests-" + UUID().uuidString)
    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
}

@Suite struct TextFileDecodingTests {
    @Test func plainUTF8() {
        let contents = TextFile.decode(Data("a: 1\nb: é\n".utf8))
        #expect(contents.text == "a: 1\nb: é\n")
        #expect(contents.format == TextFormat(encoding: .utf8, hasBOM: false, lineEnding: .lf))
        #expect(!contents.hadMixedLineEndings)
    }

    @Test func utf8BOMIsKept() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("x\n".utf8)
        let contents = TextFile.decode(data)
        #expect(contents.text == "x\n")
        #expect(contents.format.hasBOM && contents.format.encoding == .utf8)
        #expect(try TextFile.encode(contents.text, format: contents.format) == data)
    }

    @Test func utf16BothEndians() throws {
        for encoding in [TextFormat.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let format = TextFormat(encoding: encoding, hasBOM: true, lineEnding: .crlf)
            let data = try TextFile.encode("héllo\nwörld\n", format: format)
            #expect(Array(data.prefix(2)) == encoding.bom)
            let contents = TextFile.decode(data)
            #expect(contents.text == "héllo\nwörld\n")
            #expect(contents.format == format)
        }
    }

    @Test func invalidUTF8FallsBackToWindows1252() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9, 0x0A]) // "café\n" in Latin-1
        let contents = TextFile.decode(data)
        #expect(contents.text == "café\n")
        #expect(contents.format.encoding == .windows1252)
        #expect(try TextFile.encode(contents.text, format: contents.format) == data)
    }

    @Test func lineEndingsAreNormalizedAndRestored() throws {
        let crlf = TextFile.decode(Data("a\r\nb\r\n".utf8))
        #expect(crlf.text == "a\nb\n" && crlf.format.lineEnding == .crlf && !crlf.hadMixedLineEndings)
        #expect(try TextFile.encode(crlf.text, format: crlf.format) == Data("a\r\nb\r\n".utf8))

        let cr = TextFile.decode(Data("a\rb\r".utf8))
        #expect(cr.text == "a\nb\n" && cr.format.lineEnding == .cr)

        let mixed = TextFile.decode(Data("a\r\nb\r\nc\n".utf8))
        #expect(mixed.text == "a\nb\nc\n" && mixed.format.lineEnding == .crlf && mixed.hadMixedLineEndings)
    }

    @Test func unrepresentableTextIsAnError() {
        #expect(throws: TextFile.WriteError.self) {
            try TextFile.encode("emoji 🙂", format: TextFormat(encoding: .windows1252))
        }
    }

    @Test func classifiesBinaryButNotUTF16() throws {
        #expect(TextFile.classify(Data([0x50, 0x4B, 0x00, 0x01])) == .binary(fileSize: 4))
        let utf16 = try TextFile.encode("ab", format: TextFormat(encoding: .utf16LittleEndian, hasBOM: true))
        guard case .text(let contents) = TextFile.classify(utf16) else {
            Issue.record("UTF-16 with BOM should be text")
            return
        }
        #expect(contents.text == "ab")
    }
}

@Suite struct TextFileWritingTests {
    @Test func writesAtomicallyKeepingPermissions() throws {
        let scratch = Scratch()
        let url = scratch.file("deploy.sh")
        try Data("echo old\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        let fingerprint = try TextFile.write("echo new\n", format: .default, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "echo new\n")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o755)
        #expect(TextFile.fingerprint(of: url) == fingerprint)
    }

    @Test func followsSymlinks() throws {
        let scratch = Scratch()
        let target = scratch.file("real.yaml")
        let link = scratch.file("link.yaml")
        try Data("a\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        try TextFile.write("b\n", format: .default, to: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try String(contentsOf: target, encoding: .utf8) == "b\n")
    }

    @Test func createsNewFiles() throws {
        let scratch = Scratch()
        let url = scratch.file("new.txt")
        try TextFile.write("x", format: .default, to: url)
        guard case .text(let contents) = TextFile.load(url) else {
            Issue.record("expected text")
            return
        }
        #expect(contents.text == "x")
    }

    @Test func roundTripsCRLF() throws {
        let scratch = Scratch()
        let url = scratch.file("win.txt")
        try Data("one\r\ntwo\r\n".utf8).write(to: url)
        let contents = try TextFile.read(url)
        try TextFile.write(contents.text + "three\n", format: contents.format, to: url)
        #expect(try Data(contentsOf: url) == Data("one\r\ntwo\r\nthree\r\n".utf8))
    }

    @Test func loadReportsTooLargeAndMissing() throws {
        let scratch = Scratch()
        guard case .unreadable = TextFile.load(scratch.file("missing")) else {
            Issue.record("expected unreadable")
            return
        }
        let big = scratch.file("big.log")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(TextFile.maximumSize + 1))
        try handle.close()
        #expect(TextFile.load(big) == .tooLarge(fileSize: TextFile.maximumSize + 1))
    }
}

@Suite struct RecoveryStoreTests {
    @Test func savesListsAndRemovesSnapshots() throws {
        let scratch = Scratch()
        let store = RecoveryStore(directory: scratch.url)
        let base = TextFile.Fingerprint(Data("old".utf8))
        try store.save(.init(path: "/p/a.yaml", text: "new a", date: Date(timeIntervalSince1970: 1), base: base), project: "/p")
        try store.save(.init(path: "/p/b.yaml", text: "new b", date: Date(timeIntervalSince1970: 2), base: nil), project: "/p")
        try store.save(.init(path: "/q/c.yaml", text: "other", base: nil), project: "/q")

        let snapshots = store.snapshots(project: "/p")
        #expect(snapshots.map(\.path) == ["/p/a.yaml", "/p/b.yaml"])
        #expect(snapshots[0].text == "new a" && snapshots[0].base == base)
        #expect(snapshots[1].base == nil)

        // A newer snapshot of the same file replaces the old one.
        try store.save(.init(path: "/p/a.yaml", text: "newer a", date: Date(timeIntervalSince1970: 3), base: base), project: "/p")
        #expect(store.snapshots(project: "/p").map(\.text) == ["new b", "newer a"])

        store.remove(file: "/p/b.yaml", project: "/p")
        #expect(store.snapshots(project: "/p").map(\.path) == ["/p/a.yaml"])
        store.removeAll(project: "/p")
        #expect(store.snapshots(project: "/p").isEmpty)
        #expect(store.snapshots(project: "/q").count == 1)
    }

    /// The text is a plain file beside a JSON record without it, so a big
    /// buffer isn't escaped into JSON; the record alone stays tiny.
    @Test func keepsTheTextOutOfTheRecord() throws {
        let scratch = Scratch()
        let store = RecoveryStore(directory: scratch.url)
        let text = String(repeating: "line \"quoted\"\n", count: 1_000)
        try store.save(.init(path: "/p/big.log", text: text, base: nil), project: "/p")
        let files = try FileManager.default.subpathsOfDirectory(atPath: scratch.url.path)
            .map { scratch.url.appendingPathComponent($0) }
        let record = try #require(files.first { $0.pathExtension == "json" })
        let textFile = try #require(files.first { $0.pathExtension == "txt" })
        #expect(try Data(contentsOf: textFile) == Data(text.utf8))
        #expect(try Data(contentsOf: record).count < 200)
        #expect(store.snapshots(project: "/p").first?.text == text)
        store.remove(file: "/p/big.log", project: "/p")
        #expect(!FileManager.default.fileExists(atPath: textFile.path))
    }

    /// Snapshots written before the text had its own file still restore.
    @Test func readsSnapshotsWithTheTextInside() throws {
        let scratch = Scratch()
        let store = RecoveryStore(directory: scratch.url)
        try store.save(.init(path: "/p/a.yaml", text: "placeholder", base: nil), project: "/p")
        let folder = try #require(FileManager.default.contentsOfDirectory(at: scratch.url, includingPropertiesForKeys: nil).first)
        let record = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "json" })
        try FileManager.default.removeItem(at: record.deletingPathExtension().appendingPathExtension("txt"))
        try Data(#"{"path":"/p/a.yaml","text":"old style","date":0,"baseSize":3,"baseHash":7}"#.utf8).write(to: record)
        let snapshot = try #require(store.snapshots(project: "/p").first)
        #expect(snapshot.text == "old style")
        #expect(snapshot.base == TextFile.Fingerprint(size: 3, hash: 7))
    }
}

@Suite struct LanguageTests {
    @Test func detectsByNameAndExtension() {
        #expect(Language.detect(fileName: "main.tf").lineComment == "#")
        #expect(Language.detect(fileName: "values.YAML").name == "YAML")
        #expect(Language.detect(fileName: "Dockerfile").name == "Dockerfile")
        #expect(Language.detect(fileName: "package.json").lineComment == nil)
        #expect(Language.detect(fileName: "app.ts").lineComment == "//")
        #expect(Language.detect(fileName: ".gitignore").lineComment == "#")
        #expect(Language.detect(fileName: "NOTES").name == "Plain Text")
    }
}

@MainActor
@Suite struct FileWatcherTests {
    /// Editors and `Data.write(options: .atomic)` replace the file by
    /// renaming a new one over it; the watcher must follow the name.
    @Test func noticesAtomicReplacementAndLaterWrites() async throws {
        let scratch = Scratch()
        let url = scratch.file("watched.yaml")
        try Data("a\n".utf8).write(to: url)
        var events = 0
        let watcher = FileWatcher(path: url.path) { events += 1 }
        defer { watcher.stop() }

        try Data("b\n".utf8).write(to: url, options: .atomic)
        for _ in 0..<40 where events == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(events > 0)

        let seen = events
        try Data("c\n".utf8).write(to: url, options: .atomic)
        for _ in 0..<40 where events == seen { try await Task.sleep(for: .milliseconds(50)) }
        #expect(events > seen)
    }
}
