import AppKit
import Testing
@testable import MeridianEditor

@Test func moduleLinks() {
    #expect(MeridianEditor.moduleName == "MeridianEditor")
}

@Suite struct LineIndexTests {
    @Test func indexesLines() {
        let index = LineIndex("a\nbc\n\nd" as NSString)
        #expect(index.starts == [0, 2, 5, 6])
        #expect(index.line(containing: 0) == 0)
        #expect(index.line(containing: 1) == 0)
        #expect(index.line(containing: 2) == 1)
        #expect(index.line(containing: 5) == 2)
        #expect(index.line(containing: 7) == 3)
        #expect(index.start(ofLine: 99) == 6)
        #expect(LineIndex("" as NSString).lineCount == 1)
        #expect(LineIndex("x\n" as NSString).lineCount == 2)
    }

    /// Random edits, checked against indexing from scratch.
    @Test func incrementalUpdatesMatchFullScan() {
        var generator = SystemRandomNumberGenerator()
        let alphabet = ["a", "b", "\n", "\n\n", "xyz", "é", "🙂"]
        let text = NSMutableString(string: "line one\nline two\n\nthree")
        var index = LineIndex(text)
        for _ in 0..<2000 {
            let location = Int.random(in: 0...text.length, using: &generator)
            let length = Int.random(in: 0...min(6, text.length - location), using: &generator)
            let insert = (0..<Int.random(in: 0...3, using: &generator)).map { _ in alphabet.randomElement()! }.joined()
            text.replaceCharacters(in: NSRange(location: location, length: length), with: insert)
            let inserted = (insert as NSString).length
            index.update(editedRange: NSRange(location: location, length: inserted), delta: inserted - length, in: text)
            #expect(index == LineIndex(text))
            if index != LineIndex(text) { break }
        }
    }
}

@Suite struct TextEditingTests {
    private func apply(_ change: TextEditing.Change, to text: String) -> String {
        (text as NSString).replacingCharacters(in: change.range, with: change.replacement)
    }

    @Test func commentsAtCommonIndentation() {
        let text = "a:\n  b: 1\n\n  c: 2\n"
        let change = TextEditing.toggleComment(text as NSString, selection: NSRange(location: 0, length: text.utf16.count), token: "#")
        #expect(apply(change, to: text) == "# a:\n#   b: 1\n\n#   c: 2\n")
        #expect(change.selection == NSRange(location: 0, length: change.replacement.utf16.count - 1))
    }

    @Test func uncommentsWhenAllCommented() {
        let text = "  # b: 1\n  #c: 2\nnext\n"
        let selection = NSRange(location: 0, length: 17)  // ends right after the second newline
        let change = TextEditing.toggleComment(text as NSString, selection: selection, token: "#")
        #expect(apply(change, to: text) == "  b: 1\n  c: 2\nnext\n")
    }

    @Test func commentKeepsCaretOnItsCharacter() {
        let text = "  key: v\n"
        let change = TextEditing.toggleComment(text as NSString, selection: NSRange(location: 4, length: 0), token: "//")
        #expect(apply(change, to: text) == "  // key: v\n")
        #expect(change.selection == NSRange(location: 7, length: 0))
        let back = TextEditing.toggleComment(apply(change, to: text) as NSString, selection: change.selection, token: "//")
        #expect(apply(back, to: apply(change, to: text)) == text)
        #expect(back.selection == NSRange(location: 4, length: 0))
    }

    @Test func commentsABlankLine() {
        let change = TextEditing.toggleComment("\n" as NSString, selection: NSRange(location: 0, length: 0), token: "#")
        #expect(apply(change, to: "\n") == "# \n")
    }

    @Test func indentsAndOutdents() {
        let text = "a\n\n\tb\n    c\n"
        let all = NSRange(location: 0, length: text.utf16.count)
        let indented = TextEditing.indent(text as NSString, selection: all, unit: "  ")
        #expect(apply(indented, to: text) == "  a\n\n  \tb\n      c\n")
        let outdented = TextEditing.outdent(text as NSString, selection: all, tabWidth: 2)
        #expect(apply(outdented, to: text) == "a\n\nb\n  c\n")
        let caret = TextEditing.outdent("    x" as NSString, selection: NSRange(location: 1, length: 0), tabWidth: 4)
        #expect(caret.selection == NSRange(location: 0, length: 0))
    }

    @Test func newlineKeepsAndDeepensIndentation() {
        let yaml = "spec:\n  containers:" as NSString
        #expect(TextEditing.newline(yaml, caret: yaml.length, unit: "  ").text == "\n    ")
        let plain = "  name: web" as NSString
        #expect(TextEditing.newline(plain, caret: plain.length, unit: "  ").text == "\n  ")
        let braces = "resource \"x\" \"y\" {}" as NSString
        let split = TextEditing.newline(braces, caret: braces.length - 1, unit: "  ")
        #expect(split.text == "\n  \n")
        #expect(split.caretOffset == 3)
    }

    @Test func tabGoesToNextStop() {
        #expect(TextEditing.tab("ab" as NSString, caret: 2, tabWidth: 4, insertSpaces: true) == "  ")
        #expect(TextEditing.tab("\tx" as NSString, caret: 2, tabWidth: 4, insertSpaces: true) == "   ")
        #expect(TextEditing.tab("ab" as NSString, caret: 2, tabWidth: 4, insertSpaces: false) == "\t")
    }
}

@MainActor
@Suite struct CodeEditorViewTests {
    /// The editor must stay on TextKit 2 through loading, editing,
    /// configuration changes and layout (ADR 0002).
    @Test func staysOnTextKit2() {
        let editor = CodeEditorView(configuration: EditorConfiguration(font: .monospacedSystemFont(ofSize: 12, weight: .regular),
                                                                       lineComment: "#"))
        editor.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        editor.setText("a: 1\nb:\n  c: 2\n")
        editor.layoutSubtreeIfNeeded()
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.textView.toggleLineComment(nil)
        editor.update(EditorConfiguration(font: .monospacedSystemFont(ofSize: 14, weight: .regular), wrapsLines: true))
        editor.layoutSubtreeIfNeeded()
        editor.gutter.display()
        editor.textView.display()
        #expect(editor.textView.isOnTextKit2)
        #expect(editor.textView.textLayoutManager != nil)
        #expect(editor.text == "# a: 1\nb:\n  c: 2\n")
        #expect(editor.lineIndex.lineCount == 4)
        #expect(editor.cursor.line == 1)
    }

    /// Replacing the text with something shorter while a colouring asks to
    /// recolour from inside the edit (as the highlighter does on a reset)
    /// must not walk TextKit's stale layout: that threw an Objective-C
    /// exception and crashed the app on Minify JSON.
    @Test func shorterReplacementWithSynchronousRecolouring() async throws {
        let editor = CodeEditorView(configuration: EditorConfiguration(font: .monospacedSystemFont(ofSize: 12, weight: .regular)))
        // In a window, so TextKit has a viewport to walk.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { window.close() }
        let coloring = EagerColoring()
        editor.coloring = coloring
        editor.setText("{\"z\": 1.50e+3, \"a\": [1, 2, {\"deep\": {\"er\": [true, null, -0]}}], \"m\": 1E400,   \"list\": []}\n")
        editor.layoutSubtreeIfNeeded()
        editor.textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        // Without a viewport nothing is walked and the test proves nothing.
        #expect(editor.textView.textLayoutManager?.textViewportLayoutController.viewportRange != nil)
        editor.replaceAllText(with: "{\"z\":1.50e+3,\"list\":[]}\n", caret: 0, actionName: "Minify JSON")
        editor.layoutSubtreeIfNeeded()
        editor.textView.display()
        try await Task.sleep(for: .milliseconds(50))
        editor.textView.display()
        #expect(editor.text == "{\"z\":1.50e+3,\"list\":[]}\n")
        #expect(coloring.resets == 3)
    }
}

/// A colouring that asks for all text to be recoloured the moment the text
/// is reset, from inside the text storage's edit.
@MainActor
private final class EagerColoring: TextColoring {
    var invalidate: ((NSRange?) -> Void)?
    var resets = 0

    func textDidReset(_ text: NSString) {
        resets += 1
        invalidate?(nil)
    }

    func text(_ text: NSString, didChange change: TextChange) {
        invalidate?(NSRange(location: change.location, length: change.newLength))
    }

    func colors(in range: NSRange) -> [(range: NSRange, color: NSColor)] {
        [(range, .red)]
    }
}
