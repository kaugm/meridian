import CryptoKit
import Foundation

/// A fingerprint of editor text, so a buffer can tell it is back at the
/// saved text without keeping a copy of it.
///
/// The editor used to keep the whole saved text of every open tab for that
/// one comparison: another copy of each file in memory (Phase 13). The
/// length plus a SHA-256 of the UTF-16 code units tells the same thing;
/// UTF-16 because that is what the text storage holds, so the live text
/// is hashed in place, a chunk at a time, without a copy.
public struct TextDigest: Equatable, Sendable {
    /// The length in UTF-16 units: a cheap first test.
    public let length: Int
    private let hash: SHA256.Digest

    /// The digest of `text`, read in chunks.
    public init(_ text: NSString) {
        length = text.length
        var hasher = SHA256()
        let chunk = 32_768
        var buffer = [unichar](repeating: 0, count: chunk)
        var location = 0
        while location < length {
            let count = min(chunk, length - location)
            buffer.withUnsafeMutableBufferPointer { units in
                text.getCharacters(units.baseAddress!, range: NSRange(location: location, length: count))
                hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(units)[..<(count * 2)]))
            }
            location += count
        }
        hash = hasher.finalize()
    }

    /// The digest of a Swift string, as `init(_: NSString)` gives for the
    /// same text.
    public init(_ text: String) {
        self.init(text as NSString)
    }
}
