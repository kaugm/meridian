import Testing
@testable import MeridianFormats

@Test func prettyPrintsWithTheGivenIndent() throws {
    let text = #"{"b":1,"a":[1,2,{"x":null}],"e":{},"f":[]}"#
    let result = try JSONFormatter.format(text, style: .pretty(indent: "  "))
    #expect(result.text == """
    {
      "b": 1,
      "a": [
        1,
        2,
        {
          "x": null
        }
      ],
      "e": {},
      "f": []
    }
    """)
    let tabs = try JSONFormatter.format(#"{"a":[1]}"#, style: .pretty(indent: "\t"))
    #expect(tabs.text == "{\n\t\"a\": [\n\t\t1\n\t]\n}")
}

@Test func neverReordersKeysOrRewritesNumbers() throws {
    let text = #"{ "z": 1.50e+3, "a": -0, "m": 1E400, "b": 0.1000, "y": 12345678901234567890 }"#
    let pretty = try JSONFormatter.format(text, style: .pretty(indent: "  ")).text
    let minified = try JSONFormatter.format(text, style: .minified).text
    #expect(minified == #"{"z":1.50e+3,"a":-0,"m":1E400,"b":0.1000,"y":12345678901234567890}"#)
    for output in [pretty, minified] {
        let keys = try JSONDocument(text: output).root.children.map(\.key)
        #expect(keys == ["z", "a", "m", "b", "y"])
        let numbers = try JSONDocument(text: output).root.children.map(\.node.literal)
        #expect(numbers == ["1.50e+3", "-0", "1E400", "0.1000", "12345678901234567890"])
    }
}

@Test func keepsStringsExactly() throws {
    let text = "[\"a  b\", \"\\u00e9\\n\", \"{ \\\"x\\\": [1, 2] }\"]"
    #expect(try JSONFormatter.format(text, style: .minified).text
            == "[\"a  b\",\"\\u00e9\\n\",\"{ \\\"x\\\": [1, 2] }\"]")
}

@Test func keepsAFinalNewline() throws {
    #expect(try JSONFormatter.format("{\"a\": 1}\n", style: .minified).text == "{\"a\":1}\n")
    #expect(try JSONFormatter.format("{\"a\": 1}", style: .minified).text == "{\"a\":1}")
}

@Test func refusesInvalidJSON() {
    #expect(throws: JSONIssue.self) { try JSONFormatter.format("{\"a\": }", style: .minified) }
}

@Test func roundTripsPrettyAndMinified() throws {
    let text = #"{"spec":{"containers":[{"name":"api","ports":[{"containerPort":8080}]}]},"empty":[{}]}"#
    let pretty = try JSONFormatter.format(text, style: .pretty(indent: "    ")).text
    #expect(try JSONFormatter.format(pretty, style: .minified).text == text)
    #expect(try JSONFormatter.format(pretty, style: .pretty(indent: "    ")).text == pretty)
}

@Test func keepsTheCaretOnItsToken() throws {
    let text = #"{"a":1,"bb":"hello"}"#
    // Caret inside "hello", after "he" (UTF-16 offset 15).
    let caret = (text as String).utf16.count - 5
    let result = try JSONFormatter.format(text, style: .pretty(indent: "  "), caret: caret)
    let formatted = result.text
    let index = try #require(result.caret)
    let before = String(formatted.utf16.prefix(index))!
    #expect(before.hasSuffix("\"bb\": \"he"))
}

@Test func movesACaretInWhitespaceToTheNextToken() throws {
    let text = "{\n  \"a\":     1\n}"
    let caret = 9  // among the spaces before 1
    let result = try JSONFormatter.format(text, style: .minified, caret: caret)
    #expect(result.caret == 5)  // {"a":|1}
}

@Test func countsTheCaretInUTF16() throws {
    let text = "[\"é𝄞\",   1]"
    let caret = text.utf16.count - 1   // before ]
    let result = try JSONFormatter.format(text, style: .minified, caret: caret)
    #expect(result.text == "[\"é𝄞\",1]")
    #expect(result.caret == result.text.utf16.count - 1)
}
