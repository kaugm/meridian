import Foundation
import Testing
@testable import MeridianFormats

// MARK: Validation

private func firstError(_ text: String) -> (message: String, line: Int, column: Int)? {
    YAMLValidator.analyze(text).diagnostics.first { $0.severity == .error }.map { ($0.message, $0.line, $0.column) }
}

@Test func acceptsValidYAML() {
    let analysis = YAMLValidator.analyze("a: 1\nb:\n  - x\n  - y\nc: {d: [1, 2]}\n")
    #expect(analysis.diagnostics.isEmpty)
    #expect(analysis.documents.count == 1)
}

@Test func reportsBadIndentationWithItsPosition() throws {
    let found = try #require(firstError("spec:\n  replicas: 3\n template: x\n"))
    #expect(found.line == 3)
    #expect(found.message.first?.isUppercase == true)
}

@Test func reportsMappingValuesInPlainScalars() throws {
    let found = try #require(firstError("key: value: other\n"))
    #expect(found.message == "Mapping values are not allowed in this context")
    #expect((found.line, found.column) == (1, 11))
}

@Test func reportsUnclosedQuotesWhereTheyStart() throws {
    let found = try #require(firstError("a: 1\nb: \"open\nc: 2\n"))
    #expect(found.message.contains("quoted scalar"))
    #expect(found.message.contains("line 2"))
}

@Test func reportsTabIndentation() throws {
    let found = try #require(firstError("a:\n\tb: 1\n"))
    #expect(found.message == "Tabs can't be used for indentation in YAML")
    #expect((found.line, found.column) == (2, 1))
}

@Test func reportsDuplicateKeys() {
    let diagnostics = YAMLValidator.analyze("metadata:\n  name: a\n  labels: {}\n  name: b\n").diagnostics
    #expect(diagnostics.count == 1)
    #expect(diagnostics.first?.message == "Duplicate key \"name\"")
    #expect(diagnostics.first?.line == 4)
    #expect(diagnostics.first?.column == 3)
    #expect(diagnostics.first?.length == 4)
}

@Test func countsYAMLColumnsInUTF16Units() throws {
    // libyaml counts columns in Unicode scalars; the editor in UTF-16.
    let found = try #require(firstError("k: \"𝄞\" x: y\n"))
    #expect(found.column == 9)
}

@Test func findsErrorsInLaterDocuments() throws {
    let text = "kind: A\n---\nkind: B\n---\nkind: [C\n"
    let analysis = YAMLValidator.analyze(text)
    let error = try #require(analysis.diagnostics.first)
    #expect(error.line == 6 || error.line == 5)
    #expect(analysis.documents.count == 2)
}

// MARK: Documents and outline

@Test func namesKubernetesDocuments() {
    let text = """
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: api
    ---
    # the service
    apiVersion: v1
    kind: Service
    metadata:
      name: api
      namespace: web
    ---
    plain: true
    """
    let documents = YAMLValidator.analyze(text).documents
    #expect(documents.map(\.title) == ["Deployment/api", "Service/api", "Document 3"])
    #expect(documents.map(\.line) == [1, 7, 13])
}

@Test func outlinesPathsWithValues() {
    let text = """
    spec:
      template:
        spec:
          containers:
            - name: api
              image: nginx:1.27
            - name: "side car"
              image: envoy
    "app.kubernetes.io/name": web
    """
    let entries = YAMLOutline.entries(for: text)
    let paths = entries.map(\.path)
    #expect(paths.contains("spec.template.spec.containers[0].image"))
    #expect(paths.contains("spec.template.spec.containers[1].name"))
    #expect(paths.contains(#"["app.kubernetes.io/name"]"#))
    let image = entries.first { $0.path == "spec.template.spec.containers[0].image" }
    #expect(image?.value == "nginx:1.27")
    #expect(image?.line == 6)
    #expect(image?.column == 11)
    let element = entries.first { $0.path == "spec.template.spec.containers[1]" }
    #expect(element?.kind == .object)
    #expect(element?.line == 7)
}

@Test func outlinesEveryDocument() {
    let entries = YAMLOutline.entries(for: "kind: A\n---\nkind: B\n")
    #expect(entries.map(\.document) == [0, 1])
    #expect(entries.map(\.line) == [1, 3])
}

// MARK: Re-indent

/// Each `name.wN.in.yaml` re-indented to N spaces must equal
/// `name.wN.out.yaml`, be stable when re-indented again, mean the same
/// YAML, and differ from the input only in whitespace.
@Test func reindentsGoldenFiles() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden")
    let inputs = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".in.yaml") }
    #expect(inputs.count >= 3)
    for name in inputs.sorted() {
        let base = String(name.dropLast(".in.yaml".count))
        let width = try #require(Int(base.split(separator: ".").last!.dropFirst()))
        let input = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        let expected = try String(contentsOf: folder.appendingPathComponent(base + ".out.yaml"), encoding: .utf8)
        let output = try YAMLReindent.reindent(input, width: width)
        #expect(output == expected, "\(name)")
        #expect(try YAMLReindent.reindent(output, width: width) == output, "\(name) is not stable")
        #expect(input.filter { !$0.isWhitespace } == output.filter { !$0.isWhitespace }, "\(name)")
    }
}

@Test func reindentKeepsComments() throws {
    let input = "# top\na:\n    # inside\n    b: 1 # after\n# end\n"
    let output = try YAMLReindent.reindent(input, width: 2)
    #expect(output == "# top\na:\n  # inside\n  b: 1 # after\n# end\n")
}

@Test func reindentRefusesInvalidYAML() {
    #expect(throws: YAMLReindent.Failure.self) { try YAMLReindent.reindent("a: [1\n", width: 2) }
    #expect(throws: YAMLReindent.Failure.self) { try YAMLReindent.reindent("a:\n\tb: 1\n", width: 2) }
}

@Test func reindentRefusesExplicitIndentationIndicators() {
    #expect(throws: YAMLReindent.Failure.self) {
        try YAMLReindent.reindent("a: |2\n     x\n", width: 4)
    }
}

@Test func reindentKeepsTheCaretOnItsLine() throws {
    let old = "a:\n    b: 1\n    c: 2\n"
    let new = try YAMLReindent.reindent(old, width: 2)
    // After "c" on line 3: offset of "c" + 1.
    let caret = (old as NSString).range(of: "c:").location + 1
    let mapped = YAMLReindent.mapOffset(caret, from: old, to: new)
    #expect((new as NSString).substring(to: mapped).hasSuffix("\n  c"))
    // In the indentation, it stays in the (new) indentation.
    let inIndent = (old as NSString).range(of: "    b").location + 3
    #expect(YAMLReindent.mapOffset(inIndent, from: old, to: new) == 5)
}

// MARK: Go to Key search

@Test func searchesOutlinePathsKeysAndValues() {
    let entries = YAMLOutline.entries(for: """
    metadata:
      name: api
    spec:
      template:
        spec:
          containers:
            - name: api
              image: nginx:1.27
            - name: proxy
              image: envoy:1.30
    """)
    let byPath = OutlineSearch.filter(entries, query: "containers image")
    #expect(byPath.first?.path.hasSuffix("image") == true)
    #expect(OutlineSearch.filter(entries, query: "key:image").map(\.path)
            == ["spec.template.spec.containers[0].image", "spec.template.spec.containers[1].image"])
    #expect(OutlineSearch.filter(entries, query: "value: ENVOY").map(\.path) == ["spec.template.spec.containers[1].image"])
    #expect(OutlineSearch.filter(entries, query: "value:api").count == 2)
    #expect(OutlineSearch.filter(entries, query: "", limit: 3).count == 3)
    #expect(OutlineSearch.parse("Key: name") == (.key, "name"))
}
