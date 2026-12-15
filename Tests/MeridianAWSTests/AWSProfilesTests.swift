import Foundation
import Testing
@testable import MeridianAWS

@Test func parsesConfigAndCredentialsProfiles() {
    let config = """
    # a comment
    [default]
    region = eu-north-1

    [profile  staging ]
    region=eu-west-1 # inline
    sso_session = corp

    [sso-session corp]
    sso_region = us-east-1

    ; another comment
    [profile prod]
    output = json
    """
    let credentials = """
    [default]
    aws_access_key_id = AKIAEXAMPLE
    [legacy]
    aws_secret_access_key = secret
    """
    let profiles = AWSProfiles.parse(config: config, credentials: credentials)
    #expect(profiles == [
        AWSProfile(name: "default", region: "eu-north-1"),
        AWSProfile(name: "legacy"),
        AWSProfile(name: "prod"),
        AWSProfile(name: "staging", region: "eu-west-1"),
    ])
}

@Test func emptyFilesHaveNoProfiles() {
    #expect(AWSProfiles.parse(config: "", credentials: "").isEmpty)
}

@Test func loadsFromEnvironmentPaths() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = folder.appending(path: "config")
    try "[profile ops]\nregion = us-east-2\n".write(to: config, atomically: true, encoding: .utf8)

    let profiles = AWSProfiles.load(environment: ["AWS_CONFIG_FILE": config.path,
                                                  "AWS_SHARED_CREDENTIALS_FILE": folder.appending(path: "none").path],
                                    home: folder)
    #expect(profiles == [AWSProfile(name: "ops", region: "us-east-2")])
}
