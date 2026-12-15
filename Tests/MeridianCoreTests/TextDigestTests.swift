import Foundation
import Testing
@testable import MeridianCore

@Suite struct TextDigestTests {
    /// The saved text arrives as a Swift string, the live text as the
    /// editor's mutable `NSString`: the same text must digest the same.
    @Test func sameTextSameDigestWhateverTheStringType() {
        let text = String(repeating: "key: värde 🚀\n", count: 10_000)
        let live = NSMutableString(string: "")
        live.append(text)
        #expect(TextDigest(text) == TextDigest(live))
        #expect(TextDigest(text).length == (text as NSString).length)
    }

    /// A change anywhere, including one past the first chunk or a swap
    /// that keeps the length, gives a different digest.
    @Test func anyChangeDiffers() {
        let text = String(repeating: "abcdefgh", count: 20_000)
        let original = TextDigest(text)
        var late = Array(text.utf16)
        late[150_000] = UInt16(UInt8(ascii: "X"))
        #expect(TextDigest(String(decoding: late, as: UTF16.self)) != original)
        #expect(TextDigest(String(text.reversed())) != original)
        #expect(TextDigest("") == TextDigest(NSString()))
    }

    /// The clean check digests the live text on the main actor when the
    /// length matches, so it has to stay quick on a file just under the
    /// large-file size.
    @Test func digestsSeveralMegabytesQuickly() {
        let text = NSString(string: String(repeating: "  image: registry.example.com/team/app:1\n", count: 130_000))
        let start = ContinuousClock.now
        _ = TextDigest(text)
        #expect(ContinuousClock.now - start < .milliseconds(100), "5 MB took \(ContinuousClock.now - start)")
    }
}
