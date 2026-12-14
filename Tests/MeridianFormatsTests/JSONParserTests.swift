import Foundation
import Testing
@testable import MeridianFormats

// MARK: Conformance

/// Cases from JSONTestSuite (github.com/nst/JSONTestSuite), by their file
/// names there. `y_` documents must parse, `n_` documents must fail.
/// Implementation-defined `i_` cases aren't checked, except that they
/// mustn't crash.
private let accepted: [(String, String)] = [
    ("y_array_arraysWithSpaces", "[[]   ]"),
    ("y_array_empty", "[]"),
    ("y_array_empty-string", "[\"\"]"),
    ("y_array_ending_with_newline", "[\"a\"]\n"),
    ("y_array_false", "[false]"),
    ("y_array_heterogeneous", "[null, 1, \"1\", {}]"),
    ("y_array_null", "[null]"),
    ("y_array_with_1_and_newline", "[1\n]"),
    ("y_array_with_leading_space", " [1]"),
    ("y_array_with_several_null", "[1,null,null,null,2]"),
    ("y_array_with_trailing_space", "[2] "),
    ("y_number", "[123e65]"),
    ("y_number_0e+1", "[0e+1]"),
    ("y_number_0e1", "[0e1]"),
    ("y_number_after_space", "[ 4]"),
    ("y_number_double_close_to_zero", "[-0.000000000000000000000000000000000000000000000000000000000000000000000000000001]"),
    ("y_number_int_with_exp", "[20e1]"),
    ("y_number_minus_zero", "[-0]"),
    ("y_number_negative_int", "[-123]"),
    ("y_number_negative_one", "[-1]"),
    ("y_number_real_capital_e", "[1E22]"),
    ("y_number_real_capital_e_neg_exp", "[1E-2]"),
    ("y_number_real_capital_e_pos_exp", "[1E+2]"),
    ("y_number_real_exponent", "[123e45]"),
    ("y_number_real_fraction_exponent", "[123.456e78]"),
    ("y_number_real_neg_exp", "[1e-2]"),
    ("y_number_simple_real", "[123.456789]"),
    ("y_object", "{\"asd\":\"sdf\", \"dfg\":\"fgh\"}"),
    ("y_object_basic", "{\"asd\":\"sdf\"}"),
    ("y_object_duplicated_key", "{\"a\":\"b\",\"a\":\"c\"}"),
    ("y_object_empty", "{}"),
    ("y_object_empty_key", "{\"\":0}"),
    ("y_object_escaped_null_in_key", "{\"foo\\u0000bar\": 42}"),
    ("y_object_extreme_numbers", "{ \"min\": -1.0e+28, \"max\": 1.0e+28 }"),
    ("y_object_long_strings", "{\"x\":[{\"id\": \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}], \"id\": \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}"),
    ("y_object_simple", "{\"a\":[]}"),
    ("y_object_string_unicode", "{\"title\":\"\\u041f\\u043e\\u043b\\u0442\\u043e\\u0440\\u0430 \\u0417\\u0435\\u043c\\u043b\\u0435\\u043a\\u043e\\u043f\\u0430\" }"),
    ("y_object_with_newlines", "{\n\"a\": \"b\"\n}"),
    ("y_string_1_2_3_bytes_UTF-8_sequences", "[\"\\u0060\\u012a\\u12AB\"]"),
    ("y_string_accepted_surrogate_pair", "[\"\\uD801\\udc37\"]"),
    ("y_string_allowed_escapes", "[\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"]"),
    ("y_string_backslash_and_u_escaped_zero", "[\"\\\\u0000\"]"),
    ("y_string_comments", "[\"a/*b*/c/*d//e\"]"),
    ("y_string_in_array_with_leading_space", "[ \"asd\"]"),
    ("y_string_nonCharacterInUTF-8_U+FFFF", "[\"\u{FFFF}\"]"),
    ("y_string_unicode_2", "[\"⍂㈴⍂\"]"),
    ("y_string_utf8", "[\"€𝄞\"]"),
    ("y_string_with_del_character", "[\"a\u{7F}a\"]"),
    ("y_structure_lonely_false", "false"),
    ("y_structure_lonely_int", "42"),
    ("y_structure_lonely_negative_real", "-0.1"),
    ("y_structure_lonely_null", "null"),
    ("y_structure_lonely_string", "\"asd\""),
    ("y_structure_lonely_true", "true"),
    ("y_structure_string_empty", "\"\""),
    ("y_structure_trailing_newline", "[\"a\"]\n"),
    ("y_structure_true_in_array", "[true]"),
    ("y_structure_whitespace_array", " [] "),
]

private let rejected: [(String, String)] = [
    ("n_array_1_true_without_comma", "[1 true]"),
    ("n_array_colon_instead_of_comma", "[\"\": 1]"),
    ("n_array_comma_after_close", "[\"\"],"),
    ("n_array_comma_and_number", "[,1]"),
    ("n_array_double_comma", "[1,,2]"),
    ("n_array_extra_close", "[\"x\"]]"),
    ("n_array_extra_comma", "[\"\",]"),
    ("n_array_incomplete", "[\"x\""),
    ("n_array_incomplete_invalid_value", "[x"),
    ("n_array_inner_array_no_comma", "[3[4]]"),
    ("n_array_just_comma", "[,]"),
    ("n_array_just_minus", "[-]"),
    ("n_array_missing_value", "[   , \"\"]"),
    ("n_array_number_and_comma", "[1,]"),
    ("n_array_star_inside", "[*]"),
    ("n_array_unclosed", "[\"\""),
    ("n_array_unclosed_trailing_comma", "[1,"),
    ("n_incomplete_false", "[fals]"),
    ("n_incomplete_null", "[nul]"),
    ("n_incomplete_true", "[tru]"),
    ("n_number_++", "[++1234]"),
    ("n_number_+1", "[+1]"),
    ("n_number_-01", "[-01]"),
    ("n_number_-1.0.", "[-1.0.]"),
    ("n_number_.-1", "[.-1]"),
    ("n_number_.2e-3", "[.2e-3]"),
    ("n_number_0.e1", "[0.e1]"),
    ("n_number_0_capital_E", "[0E]"),
    ("n_number_1.0e+", "[1.0e+]"),
    ("n_number_1_000", "[1 000.0]"),
    ("n_number_2.e3", "[2.e3]"),
    ("n_number_9.e+", "[9.e+]"),
    ("n_number_Inf", "[Inf]"),
    ("n_number_NaN", "[NaN]"),
    ("n_number_hex_1_digit", "[0x1]"),
    ("n_number_infinity", "[Infinity]"),
    ("n_number_minus_space_1", "[- 1]"),
    ("n_number_neg_with_garbage_at_end", "[-1x]"),
    ("n_number_real_without_fractional_part", "[1.]"),
    ("n_number_with_leading_zero", "[012]"),
    ("n_object_bad_value", "[\"x\", truth]"),
    ("n_object_comma_instead_of_colon", "{\"x\", null}"),
    ("n_object_double_colon", "{\"x\"::\"b\"}"),
    ("n_object_missing_colon", "{\"a\" b}"),
    ("n_object_missing_key", "{:\"b\"}"),
    ("n_object_missing_semicolon", "{\"a\" \"b\"}"),
    ("n_object_missing_value", "{\"a\":"),
    ("n_object_no-colon", "{\"a\""),
    ("n_object_non_string_key", "{1:1}"),
    ("n_object_single_quote", "{'a':0}"),
    ("n_object_trailing_comma", "{\"id\":0,}"),
    ("n_object_trailing_comment", "{\"a\":\"b\"}/**/"),
    ("n_object_unquoted_key", "{a: \"b\"}"),
    ("n_object_with_trailing_garbage", "{\"a\": true} \"x\""),
    ("n_single_space", " "),
    ("n_string_escape_x", "[\"\\x00\"]"),
    ("n_string_escaped_ctrl_char_tab", "[\"\\\t\"]"),
    ("n_string_incomplete_escape", "[\"\\\"]"),
    ("n_string_incomplete_surrogate_escape_invalid", "[\"\\uD800\\uD800\\x\"]"),
    ("n_string_invalid_unicode_escape", "[\"\\uqqqq\"]"),
    ("n_string_no_quotes_with_bad_escape", "[\\n]"),
    ("n_string_single_quote", "['single quote']"),
    ("n_string_unescaped_newline", "[\"new\nline\"]"),
    ("n_string_unescaped_tab", "[\"\t\"]"),
    ("n_structure_angle_bracket_.", "<.>"),
    ("n_structure_array_with_unclosed_string", "[\"asd]"),
    ("n_structure_capitalized_True", "[True]"),
    ("n_structure_close_unopened_array", "1]"),
    ("n_structure_double_array", "[][]"),
    ("n_structure_end_array", "]"),
    ("n_structure_lone-open-bracket", "["),
    ("n_structure_no_data", ""),
    ("n_structure_object_unclosed_no_value", "{\"\":"),
    ("n_structure_open_object", "{"),
    ("n_structure_trailing_#", "{\"a\":\"b\"}#{}"),
    ("n_structure_whitespace_formfeed", "[\u{0C}]"),
    ("n_structure_unclosed_array", "[1"),
    ("n_structure_unclosed_object", "{\"asd\":\"asd\""),
]

@Test(arguments: accepted.map(\.1))
func acceptsValidJSON(_ text: String) {
    #expect(JSONParser.check(text).error == nil, "rejected: \(text)")
}

@Test(arguments: rejected.map(\.1))
func rejectsInvalidJSON(_ text: String) {
    #expect(JSONParser.check(text).error != nil, "accepted: \(text)")
}

@Test func survivesDeepNesting() throws {
    // n_structure_100000_opening_arrays: no recursion, so no stack overflow.
    #expect(JSONParser.check(String(repeating: "[", count: 100_000)).error != nil)
    let deep = String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)
    #expect(JSONParser.check(deep).error == nil)
}

@Test func toleratesImplementationDefinedCases() {
    // i_ cases: lone surrogates and huge numbers are accepted as written.
    #expect(JSONParser.check("[\"\\uDADA\"]").error == nil)
    #expect(JSONParser.check("[1E400]").error == nil)
    #expect(JSONParser.check("[123123123123123123123123123123]").error == nil)
}

// MARK: Messages and positions

/// The error for `text`, with its 1-based line and UTF-16 column.
private func error(_ text: String) -> (message: String, line: Int, column: Int)? {
    guard let diagnostic = JSONParser.diagnostics(for: text).first(where: { $0.severity == .error }) else { return nil }
    return (diagnostic.message, diagnostic.line, diagnostic.column)
}

@Test func reportsMissingCommaInObject() throws {
    let text = """
    {
      "a": 1
      "b": 2
    }
    """
    let found = try #require(error(text))
    #expect(found.message == "Expected ',' or '}' after property value")
    #expect(found.line == 3)
    #expect(found.column == 3)
}

@Test func reportsMissingCommaInArray() throws {
    let found = try #require(error("[1 2]"))
    #expect(found.message == "Expected ',' or ']' after array element")
    #expect(found.column == 4)
}

@Test func reportsTrailingComma() throws {
    let found = try #require(error("{\"a\": 1,\n}"))
    #expect(found.message == "Trailing comma: expected a property name before '}'")
    #expect((found.line, found.column) == (2, 1))
    #expect(try #require(error("[1, 2,]")).message == "Trailing comma: expected a value before ']'")
}

@Test func reportsUnquotedKeyAndSingleQuotes() throws {
    #expect(try #require(error("{a: 1}")).message == "Property names must be in double quotes")
    #expect(try #require(error("['x']")).message == "Strings must use double quotes")
}

@Test func reportsMissingColon() throws {
    let found = try #require(error("{\"a\" 1}"))
    #expect(found.message == "Expected ':' after property name")
    #expect(found.column == 6)
}

@Test func reportsUnterminatedStringAtItsQuote() throws {
    let found = try #require(error("{\"a\": \"abc}"))
    #expect(found.message == "Unterminated string")
    #expect(found.column == 7)
}

@Test func reportsBadNumbersAndWords() throws {
    #expect(try #require(error("[012]")).message == "Numbers can't have leading zeros")
    #expect(try #require(error("[1.]")).message == "Expected a digit after '.'")
    #expect(try #require(error("[1e+]")).message == "Expected a digit in the exponent")
    #expect(try #require(error("[True]")).message == "Unexpected 'True': JSON's literals are true, false and null")
    #expect(try #require(error("[tru]")).message == "Unexpected 'tru': JSON's literals are true, false and null")
}

@Test func reportsEndOfFileAndTrailingContent() throws {
    #expect(try #require(error("")).message == "Empty document: expected a value")
    #expect(try #require(error("{\"a\": [1, 2")).message == "Unexpected end of file: expected ',' or ']'")
    let trailing = try #require(error("{}\n{}"))
    #expect(trailing.message == "Unexpected content after the end of the document")
    #expect((trailing.line, trailing.column) == (2, 1))
}

@Test func reportsCommentsAsNotAllowed() throws {
    #expect(try #require(error("{\n  // note\n  \"a\": 1\n}")).message == "Comments aren't allowed in JSON")
}

@Test func countsColumnsInUTF16Units() throws {
    // "é" is two UTF-8 bytes but one UTF-16 unit; "𝄞" is four and two.
    let found = try #require(error("[\"é𝄞\" 1]"))
    #expect(found.column == 8)
}

@Test func warnsAboutDuplicateKeys() throws {
    let diagnostics = JSONParser.diagnostics(for: "{\n  \"a\": 1,\n  \"b\": {\"a\": 2},\n  \"a\": 3\n}")
    #expect(diagnostics.count == 1)
    let warning = try #require(diagnostics.first)
    #expect(warning.severity == .warning)
    #expect(warning.message == "Duplicate key \"a\"")
    #expect((warning.line, warning.column, warning.length) == (4, 3, 3))
}

// MARK: Lazy DOM

@Test func readsTheDocumentLazily() throws {
    let document = try JSONDocument(text: """
    {"name": "api", "replicas": 3, "ports": [80, 443], "tags": {}, "note": "a\\nb \\u00e9", "big": 1.50e+3, "on": true, "off": null}
    """)
    let root = document.root
    #expect(root.kind == .object)
    let children = root.children
    #expect(children.map(\.key) == ["name", "replicas", "ports", "tags", "note", "big", "on", "off"])
    #expect(children[0].node.stringValue == "api")
    #expect(children[1].node.literal == "3")
    #expect(children[2].node.kind == .array)
    #expect(children[2].node.children.map(\.node.literal) == ["80", "443"])
    #expect(children[2].node.children.map(\.index) == [0, 1])
    #expect(children[3].node.childCount == 0)
    #expect(children[4].node.stringValue == "a\nb é")
    #expect(children[5].node.literal == "1.50e+3")
    #expect(children[6].node.kind == .bool)
    #expect(children[7].node.kind == .null)
}

@Test func findsTheNodeAtAPath() throws {
    let document = try JSONDocument(text: #"{"spec": {"containers": [{"image": "nginx"}, {"image": "envoy"}]}}"#)
    let node = try #require(document.root.node(atPath: ["spec", "containers", "1", "image"]))
    #expect(node.stringValue == "envoy")
}

@Test func keepsKeyOrderInTheOutline() throws {
    let entries = JSONOutline.entries(for: """
    {
      "z": 1,
      "a": {"m": [true, "x"]},
      "dot.key": null
    }
    """)
    #expect(entries.map(\.path) == ["z", "a", "a.m", "a.m[0]", "a.m[1]", #"["dot.key"]"#])
    #expect(entries.map(\.line) == [2, 3, 3, 3, 3, 4])
    #expect(entries[0].value == "1")
    #expect(entries[4].value == "x")
    #expect(entries[2].value == nil)
    #expect(entries[1].column == 3)
}

@Test func parsesFiftyMegabytesQuickly() throws {
    var text = "["
    let item = #"{"id": 12345, "name": "resource-name", "tags": {"env": "prod", "team": "infra"}, "values": [1, 2.5, true, null]}"#
    let count = 50_000_000 / item.utf8.count
    text.reserveCapacity(count * (item.utf8.count + 2))
    for index in 0..<count {
        if index > 0 { text += ",\n" }
        text += item
    }
    text += "]"
    let bytes = Array(text.utf8)
    let start = ContinuousClock.now
    let document = try JSONDocument(bytes: bytes)
    let elapsed = ContinuousClock.now - start
    #expect(document.root.childCount == count)
    // Debug builds are several times slower than release; this only
    // catches something gone quadratic.
    #expect(elapsed < .seconds(20))
}

// MARK: Search

@Test func searchesKeysAndValues() throws {
    let document = try JSONDocument(text: """
    {"resources": [{"type": "aws_s3_bucket", "name": "logs"}, {"type": "aws_iam_role", "name": "Bucket-Reader"}]}
    """)
    let matches = JSONSearch.matches(in: document, query: "bucket")
    #expect(matches.map(\.path) == ["resources[0].type", "resources[1].name"])
    #expect(matches[1].components == [.key("resources"), .index(1), .key("name")])
    #expect(JSONSearch.matches(in: document, query: "TYPE").count == 2)
    let position = document.position(of: matches[1].offset)
    #expect(position.line == 1)
}

@Test func searchesDottedPaths() throws {
    let document = try JSONDocument(text: """
    {"attributes": {"values": {"private_key": {"pem": "x"}, "private_key_id": "k1", "public": "y"}},
     "tags": [{"Name": "a"}], "other": {"private_key": "z"}}
    """)
    // The member whose path ends in the query, not the members below it.
    #expect(JSONSearch.matches(in: document, query: "values.private_key").map(\.path)
            == ["attributes.values.private_key", "attributes.values.private_key_id"])
    // A whole path, jq's leading dot, any case, and indices.
    #expect(JSONSearch.matches(in: document, query: ".Attributes.values.public").map(\.path)
            == ["attributes.values.public"])
    #expect(JSONSearch.matches(in: document, query: "tags[0].name").map(\.path) == ["tags[0].Name"])
    // A trailing dot lists a member's children.
    #expect(JSONSearch.matches(in: document, query: "private_key.").map(\.path)
            == ["attributes.values.private_key.pem"])
    #expect(JSONSearch.matches(in: document, query: "values.missing").isEmpty)
}
