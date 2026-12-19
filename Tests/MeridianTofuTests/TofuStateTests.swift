import Foundation
import MeridianFormats
import Testing
@testable import MeridianTofu

/// `tofu show -json` output captured from a real OpenTofu 1.12 project:
/// nested local modules, `count`, `for_each`, a data source and a
/// sensitive value.
func fixture(_ name: String) throws -> JSONDocument {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try JSONDocument(bytes: [UInt8](try Data(contentsOf: url)))
}

/// A synthetic `tofu show -json` document of `count` resources spread over
/// nested modules with `count` and `for_each` keys, data sources and a
/// sensitive password on every tenth resource: the shape of a large
/// production state, for the 5k budget (ARCHITECTURE §5).
func largeState(count: Int) -> String {
    let types = ["aws_s3_bucket", "aws_iam_role", "aws_subnet", "aws_security_group", "aws_instance",
                 "aws_route53_record", "aws_lambda_function", "aws_db_instance"]
    func resource(_ module: String, _ index: Int) -> String {
        let type = types[index % types.count]
        let isData = index % 25 == 0
        let key = index % 3 == 0 ? "[\(index % 7)]" : (index % 3 == 1 ? "[\\\"k\(index)\\\"]" : "")
        let indexField = index % 3 == 0 ? "\"index\":\(index % 7)," : (index % 3 == 1 ? "\"index\":\"k\(index)\"," : "")
        let local = (isData ? "data." : "") + "\(type).r\(index)\(key)"
        let address = module.isEmpty ? local : module + "." + local
        let secret = index % 10 == 0
        return """
        {"address":"\(address)","mode":"\(isData ? "data" : "managed")","type":"\(type)","name":"r\(index)",\(indexField)\
        "provider_name":"registry.opentofu.org/hashicorp/aws","schema_version":0,\
        "values":{"id":"id-\(index)","arn":"arn:aws:x:eu-west-1:123456789012:r/\(index)",\
        "tags":{"env":"\(index % 2 == 0 ? "prod" : "staging")","team":"t\(index % 5)"},\
        "password":"\(secret ? "s3cret-\(index)" : "")","rules":[{"port":\(index % 1000),"cidr":"10.0.\(index % 255).0/24"}]},\
        "sensitive_values":{"tags":{},"password":\(secret),"rules":[{}]},"depends_on":["aws_iam_role.r1"]}
        """
    }
    let perModule = max(1, count / 10)
    var index = 0
    func module(_ address: String, depth: Int) -> String {
        var resources: [String] = []
        for _ in 0..<perModule where index < count {
            resources.append(resource(address, index))
            index += 1
        }
        var children: [String] = []
        if depth < 2 {
            for child in ["net", "app[\\\"a\\\"]"] {
                let childAddress = (address.isEmpty ? "" : address + ".") + "module.\(child)"
                children.append(module(childAddress, depth: depth + 1))
            }
        }
        let addressField = address.isEmpty ? "" : "\"address\":\"\(address)\","
        return "{\(addressField)\"resources\":[\(resources.joined(separator: ","))]"
            + (children.isEmpty ? "" : ",\"child_modules\":[\(children.joined(separator: ","))]") + "}"
    }
    var root = module("", depth: 0)
    // Whatever didn't fit the module layout goes to the root module.
    if index < count {
        var extra: [String] = []
        while index < count { extra.append(resource("", index)); index += 1 }
        root = root.replacingOccurrences(of: "\"resources\":[", with: "\"resources\":[\(extra.joined(separator: ",")),",
                                         options: [], range: root.range(of: "\"resources\":["))
    }
    return "{\"format_version\":\"1.0\",\"terraform_version\":\"1.12.5\",\"values\":{\"root_module\":\(root)}}"
}

@Suite struct TofuStateIndexTests {
    @Test func indexesNestedModules() throws {
        let state = try TofuState(showJSON: try fixture("nested-state.json"))
        #expect(state.source == .json)
        #expect(state.tofuVersion == "1.12.5")
        #expect(state.resources.count == 8)
        #expect(state.root.totalCount == 8)
        let names = state.root.children.map { state.modules[$0].address }
        #expect(names == ["module.net"])
        let net = state.modules[state.root.children[0]]
        #expect(net.totalCount == 3)
        #expect(net.resources.map { state.resources[$0].address } == ["module.net.terraform_data.vpc"])
        let subnets = state.modules[net.children[0]]
        #expect(subnets.name == "module.subnets")
        #expect(subnets.resources.map { state.resources[$0].parts.key } == ["\"a\"", "\"b\""])
    }

    @Test func readsModesKeysAndProviders() throws {
        let state = try TofuState(showJSON: try fixture("nested-state.json"))
        let data = try #require(state.resource(at: "data.terraform_remote_state.base"))
        #expect(data.parts.mode == .data)
        #expect(data.providerName == "terraform.io/builtin/terraform")
        let worker = try #require(state.resource(at: "terraform_data.worker[1]"))
        #expect(worker.parts.key == "1")
        #expect(worker.parts.local == "terraform_data.worker[1]")
        let node = try #require(state.node(of: worker))
        #expect(node.node(atPath: ["values", "input", "name"])?.stringValue == "worker-1")
    }

    @Test func readsOutputsWithoutSensitiveValues() throws {
        let state = try TofuState(showJSON: try JSONDocument(text: """
        {"format_version":"1.0","values":{"outputs":{
        "zone":{"sensitive":false,"type":"string","value":"eu-west-1a"},
        "password":{"sensitive":true,"type":"string","value":"hunter2"},
        "ids":{"sensitive":false,"type":["list","string"],"value":["a","b"]},
        "count":{"sensitive":false,"type":"number","value":3}},"root_module":{}}}
        """))
        #expect(state.outputs == [
            TofuStateOutput(name: "count", value: "3"),
            TofuStateOutput(name: "ids", value: #"["a", "b"]"#),
            TofuStateOutput(name: "password", value: nil),
            TofuStateOutput(name: "zone", value: "eu-west-1a"),
        ])
        #expect(try TofuState(showJSON: try fixture("nested-state.json")).outputs
                == [TofuStateOutput(name: "db_password", value: nil)])
    }

    @Test func countsManagedResourcesOnly() throws {
        let state = try TofuState(showJSON: try fixture("nested-state.json"))
        #expect(state.managedCount == state.resources.filter { $0.parts.mode == .managed }.count)
        #expect(state.managedCount < state.resources.count)
    }

    @Test func emptyStateHasNoResources() throws {
        let state = try TofuState(showJSON: try JSONDocument(text: #"{"format_version":"1.0"}"#))
        #expect(state.isEmpty)
        #expect(state.modules.count == 1)
    }

    @Test func rejectsOtherJSON() throws {
        #expect(throws: TofuStateError.notAState) { try TofuState(showJSON: try JSONDocument(text: "[1]")) }
    }

    @Test func buildsTreeFromStateList() {
        let output = """
        aws_vpc.main
        data.aws_ami.ubuntu
        module.net["a.b"].module.sub.aws_subnet.private["x.y"]
        module.net["a.b"].aws_route.r[0]

        """
        let state = TofuState(addresses: TofuStateList.parse(output))
        #expect(state.source == .addresses)
        #expect(state.resources.count == 4)
        let net = state.modules[state.root.children[0]]
        #expect(net.address == "module.net[\"a.b\"]")
        #expect(net.totalCount == 2)
        #expect(state.modules[net.children[0]].address == "module.net[\"a.b\"].module.sub")
        #expect(state.node(of: state.resources[0]) == nil)
    }

    /// ARCHITECTURE §5: the tree is visible under a second after `show
    /// -json` returns. Parsing, indexing and a first search of 5k resources
    /// stay well inside that, even in a debug build.
    @Test func indexesFiveThousandResourcesQuickly() throws {
        let text = largeState(count: 5_000)
        let clock = ContinuousClock()
        var state: TofuState?
        let elapsed = try clock.measure {
            state = try TofuState(showJSON: try JSONDocument(text: text))
        }
        let indexed = try #require(state)
        #expect(indexed.resources.count == 5_000)
        #expect(indexed.root.totalCount == 5_000)
        #expect(elapsed < .seconds(1), "indexing took \(elapsed)")

        var found: [TofuStateMatch] = []
        let searchTime = clock.measure {
            found = TofuStateSearch.matches(in: indexed, query: TofuStateQuery("aws_subnet tags.env=prod"))
        }
        #expect(!found.isEmpty)
        #expect(searchTime < .seconds(1), "searching took \(searchTime)")
    }
}

@Suite struct TofuAddressTests {
    @Test func parsesModulesDataAndKeys() throws {
        let address = try #require(TofuAddress(#"module.a["x.y"].module.b.data.aws_ami.ubuntu["k"]"#))
        #expect(address.module == #"module.a["x.y"].module.b"#)
        #expect(address.mode == .data)
        #expect(address.type == "aws_ami")
        #expect(address.name == "ubuntu")
        #expect(address.key == #""k""#)
        #expect(address.full == #"module.a["x.y"].module.b.data.aws_ami.ubuntu["k"]"#)
        #expect(TofuAddress.moduleNames(address.module) == ["a", "b"])
    }

    @Test func rejectsNonAddresses() {
        #expect(TofuAddress("module.only") == nil)
        #expect(TofuAddress("justone") == nil)
        #expect(TofuAddress("a.b.c") == nil)
    }
}

@Suite struct TofuStateSearchTests {
    private func state() throws -> TofuState {
        try TofuState(showJSON: try fixture("nested-state.json"))
    }

    private func addresses(_ query: String) throws -> [String] {
        let state = try state()
        return TofuStateSearch.matches(in: state, query: TofuStateQuery(query)).map { state.resources[$0.resource].address }
    }

    @Test func matchesAddressAndTypeIgnoringCase() throws {
        #expect(try addresses("WORKER") == ["terraform_data.worker[0]", "terraform_data.worker[1]"])
        #expect(try addresses("terraform_remote_state") == ["data.terraform_remote_state.base"])
        #expect(try addresses(#"subnets private["a"]"#) == [#"module.net.module.subnets.terraform_data.private["a"]"#])
    }

    @Test func matchesAttributes() throws {
        #expect(try addresses("input.zone=b") == [#"module.net.module.subnets.terraform_data.private["b"]"#])
        #expect(try addresses("input.tags.team=ops") == ["terraform_data.logs"])
        #expect(try addresses("worker input.name=worker-0") == ["terraform_data.worker[0]"])
        #expect(try addresses("input.versioning=") == ["terraform_data.logs"])
    }

    /// A search must not reveal what a hidden value is.
    @Test func neverMatchesSensitiveValues() throws {
        #expect(try addresses("input.password=hunter2").isEmpty)
        #expect(try addresses("input.password=").isEmpty)
        #expect(try addresses("input.username=admin") == ["terraform_data.secret"])
    }

    @Test func findsOutputsByNameOnly() throws {
        let state = try TofuState(showJSON: try JSONDocument(text: """
        {"format_version":"1.0","values":{"outputs":{
        "vpc_id":{"sensitive":false,"type":"string","value":"vpc-123"},
        "vpc_cidr":{"sensitive":false,"type":"string","value":"10.0.0.0/16"},
        "db_password":{"sensitive":true,"type":"string","value":"hunter2"}},"root_module":{}}}
        """))
        func names(_ query: String) -> [String] {
            TofuStateSearch.outputs(in: state, query: TofuStateQuery(query)).map(\.output.name)
        }
        #expect(names("VPC") == ["vpc_cidr", "vpc_id"])
        #expect(names("vpc id") == ["vpc_cidr", "vpc_id"].filter { $0.contains("id") })
        #expect(names("output.vpc_i") == ["vpc_id"])
        #expect(names("output.") == ["db_password", "vpc_cidr", "vpc_id"])
        #expect(names("password") == ["db_password"])
        // Neither values nor the word "output" alone, nor attributes.
        #expect(names("hunter2").isEmpty)
        #expect(names("vpc-123").isEmpty)
        #expect(names("output").isEmpty)
        #expect(names("vpc cidr_block=10").isEmpty)
        let match = try #require(TofuStateSearch.outputs(in: state, query: TofuStateQuery("_id")).first)
        #expect(match.output.address == "output.vpc_id")
        #expect(match.ranges == [10..<13])
    }

    @Test func highlightsEveryOccurrence() {
        let ranges = TofuStateSearch.ranges(of: ["net", "et"], in: "module.net.aws_net")
        #expect(ranges == [7..<10, 15..<18])
    }

    @Test func recognizesResourceShapedWords() {
        #expect(TofuStateQuery.looksLikeResource("aws_vpc"))
        #expect(TofuStateQuery.looksLikeResource("aws_vpc.main"))
        #expect(TofuStateQuery.looksLikeResource("module.net.aws_subnet"))
        #expect(!TofuStateQuery.looksLikeResource("readme"))
        #expect(!TofuStateQuery.looksLikeResource("_private"))
        #expect(!TofuStateQuery.looksLikeResource("Foo_Bar"))
        #expect(!TofuStateQuery.looksLikeResource("two words"))
    }
}

@Suite struct SensitiveMaskTests {
    @Test func marksSensitiveLeavesAndTheirContainers() throws {
        let state = try TofuState(showJSON: try fixture("nested-state.json"))
        let secret = try #require(state.resource(at: "terraform_data.secret"))
        let node = try #require(state.node(of: secret))
        let mask = SensitiveMask(resource: node)
        #expect(mask.isSensitive([.key("input"), .key("password")]))
        #expect(!mask.isSensitive([.key("input"), .key("username")]))
        #expect(!mask.isSensitive([.key("input")]))
        #expect(mask.containsSensitive([.key("input")]))
        #expect(mask.containsSensitive([]))
        #expect(!mask.containsSensitive([.key("output")]))
    }

    @Test func aSensitiveContainerHidesEverythingInIt() throws {
        let document = try JSONDocument(text: #"{"values":{"a":{"b":[1,2]}},"sensitive_values":{"a":true}}"#)
        let mask = SensitiveMask(resource: document.root)
        #expect(mask.isSensitive([.key("a"), .key("b"), .index(1)]))
        #expect(SensitiveMask.none.isSensitive([.key("a")]) == false)
    }

    @Test func listsMarkElements() throws {
        let document = try JSONDocument(text: #"{"sensitive_values":{"l":[false,true]}}"#)
        let mask = SensitiveMask(resource: document.root)
        #expect(!mask.isSensitive([.key("l"), .index(0)]))
        #expect(mask.isSensitive([.key("l"), .index(1)]))
    }
}

@Suite struct TofuStateRowsTests {
    private static let json = """
    {"format_version":"1.0","values":{"root_module":{"resources":[
    {"address":"aws_s3_bucket.logs","mode":"managed","type":"aws_s3_bucket","name":"logs",
    "provider_name":"registry.opentofu.org/hashicorp/aws",
    "values":{"acl":"private","arn":"arn:aws:s3:::logs","bucket":"logs-1","force_destroy":false,"id":"logs-1",
    "policy":"","secret":"hunter2","tags":{"env":"prod"}},"sensitive_values":{"secret":true}}],
    "child_modules":[{"address":"module.net","resources":[
    {"address":"module.net.aws_vpc.main","mode":"managed","type":"aws_vpc","name":"main",
    "values":{"id":"vpc-1"},"sensitive_values":{}}]}]}}}
    """

    @Test func listsOnlyWhatIsExpanded() throws {
        let state = try TofuState(showJSON: try JSONDocument(text: Self.json))
        let closed = TofuStateRows.rows(of: state, expanded: [])
        #expect(closed.map(\.id) == ["module.net", "aws_s3_bucket.logs"])
        #expect(closed.allSatisfy { $0.isExpandable && !$0.isExpanded && $0.depth == 0 })

        let open = TofuStateRows.rows(of: state, expanded: ["module.net", "module.net.aws_vpc.main"])
        #expect(open.map(\.id) == ["module.net", "module.net.aws_vpc.main", "module.net.aws_vpc.main id",
                                   "aws_s3_bucket.logs"])
        #expect(open.map(\.depth) == [0, 1, 2, 0])
    }

    /// The id first, no empty, boolean or repeated values (the bucket is
    /// the id), sensitive ones without their value, the provider last.
    @Test func factsStartWithTheIDAndHideSecrets() throws {
        let state = try TofuState(showJSON: try JSONDocument(text: Self.json))
        let bucket = try #require(state.resource(at: "aws_s3_bucket.logs"))
        #expect(TofuStateRows.facts(of: bucket, in: state) == [
            TofuResourceFact(name: "id", value: "logs-1"),
            TofuResourceFact(name: "arn", value: "arn:aws:s3:::logs"),
            TofuResourceFact(name: "acl", value: "private"),
            TofuResourceFact(name: "secret", value: nil),
            TofuResourceFact(name: "provider", value: "hashicorp/aws"),
        ])
    }

    @Test func resourcesFromAStateListDoNotExpand() {
        let state = TofuState(addresses: ["aws_vpc.main"])
        let rows = TofuStateRows.rows(of: state, expanded: ["aws_vpc.main"])
        #expect(rows.map(\.isExpandable) == [false])
        #expect(rows.count == 1)
    }
}
