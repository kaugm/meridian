import Foundation
import Testing
@testable import MeridianCore

@Suite struct FileScanCacheTests {
    private let early = FileSignature(size: 10, modified: Date(timeIntervalSince1970: 100))

    @Test func unchangedFileReusesItsValue() {
        var cache = FileScanCache<Int>()
        cache.store(3, for: "a.yaml", signature: early)
        #expect(cache.value(for: "a.yaml", signature: early) == 3)
    }

    @Test func changedSizeOrDateMeansReadAgain() {
        var cache = FileScanCache<Int>()
        cache.store(3, for: "a.yaml", signature: early)
        #expect(cache.value(for: "a.yaml", signature: FileSignature(size: 11, modified: early.modified)) == nil)
        #expect(cache.value(for: "a.yaml", signature: FileSignature(size: 10, modified: Date(timeIntervalSince1970: 101))) == nil)
        #expect(cache.value(for: "b.yaml", signature: early) == nil)
    }

    @Test func keepOnlyDropsTheRest() {
        var cache = FileScanCache<Int>()
        cache.store(1, for: "a.yaml", signature: early)
        cache.store(2, for: "dir/b.json", signature: early)
        cache.keep(only: ["dir/b.json"])
        #expect(cache.count == 1)
        #expect(cache.value(for: "a.yaml", signature: early) == nil)
    }

    @Test func pathsInFolderAreDirectChildrenOnly() {
        var cache = FileScanCache<Int>()
        cache.store(1, for: "a.yaml", signature: early)
        cache.store(2, for: "dir/b.json", signature: early)
        cache.store(3, for: "dir/sub/c.yaml", signature: early)
        #expect(cache.paths(in: "") == ["a.yaml"])
        #expect(cache.paths(in: "dir") == ["dir/b.json"])
    }

    @Test func signatureOfMissingFileOrFolderIsNil() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "scan-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(FileSignature.of(folder) == nil)
        #expect(FileSignature.of(folder.appending(path: "missing")) == nil)
        try Data("abc".utf8).write(to: folder.appending(path: "f.yaml"))
        #expect(FileSignature.of(folder.appending(path: "f.yaml"))?.size == 3)
    }
}
