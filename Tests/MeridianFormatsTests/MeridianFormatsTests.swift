import Testing
@testable import MeridianFormats

@Test func moduleLinks() {
    #expect(MeridianFormats.moduleName == "MeridianFormats")
}

@Test func detectsFormatsByName() {
    #expect(DataFormat.detect(fileName: "values.yaml") == .yaml)
    #expect(DataFormat.detect(fileName: "ci.YML") == .yaml)
    #expect(DataFormat.detect(fileName: "package.json") == .json)
    #expect(DataFormat.detect(fileName: "terraform.tfstate") == .json)
    #expect(DataFormat.detect(fileName: "terraform.tfstate.backup") == .json)
    #expect(DataFormat.detect(fileName: "tsconfig.jsonc") == nil)
    #expect(DataFormat.detect(fileName: "main.tf") == nil)
}

@Test func analyzesEitherFormat() {
    #expect(DataFormat.json.analyze("{\"a\": }").hasErrors)
    #expect(!DataFormat.json.analyze("{\"a\": 1}").hasErrors)
    #expect(DataFormat.yaml.analyze("a: [1\n").hasErrors)
    #expect(DataFormat.yaml.analyze("a: 1\n---\nb: 2\n").documents.count == 2)
}
