import Testing
@testable import MeridianCore

@Suite struct FileTypeQueryTests {
    @Test func splitsTypesFromText() {
        let query = FileTypeQuery("main  .tf *.TFVARS vpc")
        #expect(query.types == [".tf", ".tfvars"])
        #expect(query.text == "main vpc")
        #expect(query.hasTypes)
    }

    @Test func onlyTypeShapedWordsAreTypes() {
        // A lone dot, regex-like words and dotted paths stay text.
        for word in [".", "*.", ".*", "..tf", ".tf.", "a.tf", ".tf/x", "\\.tf"] {
            let query = FileTypeQuery(word)
            #expect(!query.hasTypes, "\(word)")
            #expect(query.text == word)
        }
        #expect(FileTypeQuery(".tf.json").types == [".tf.json"])
        #expect(FileTypeQuery(".tf .TF").types == [".tf"])
    }

    @Test func acceptsNamesEndingInAType() {
        let query = FileTypeQuery(".tf .json")
        #expect(query.accepts("main.tf"))
        #expect(query.accepts("MAIN.TF"))
        #expect(query.accepts("plan.tf.json"))
        #expect(!query.accepts("terraform.tfvars"))
        #expect(!query.accepts("tf"))
        #expect(FileTypeQuery("vpc").accepts("anything.yaml"))
        #expect(FileTypeQuery(".gitignore").accepts(".gitignore"))
    }

    @Test func highlightsTheLongestMatchingType() {
        let query = FileTypeQuery(".json .tf.json")
        #expect(query.typePositions(in: "a.tf.json") == Array(1..<9))
        #expect(query.typePositions(in: "a.json") == Array(1..<6))
        #expect(query.typePositions(in: "a.yaml").isEmpty)
    }
}
