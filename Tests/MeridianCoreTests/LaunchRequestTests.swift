import Foundation
import Testing
@testable import MeridianCore

@Suite struct LaunchRequestTests {
    @Test func roundTripsThroughURL() throws {
        let request = LaunchRequest(
            path: "/Users/me/dev/my infra & co",
            newWindow: true,
            callerPATH: "/opt/homebrew/bin:/usr/bin",
            awsVariableNames: ["AWS_PROFILE", "AWS_SESSION_TOKEN"]
        )
        #expect(request.url.scheme == "meridian")
        #expect(LaunchRequest(url: request.url) == request)
    }

    @Test func minimalURL() {
        let request = LaunchRequest(path: "/tmp")
        #expect(request.url.absoluteString == "meridian://open?path=/tmp")
        #expect(LaunchRequest(url: request.url) == request)
    }

    @Test func decodesFileURL() {
        #expect(LaunchRequest(url: URL(fileURLWithPath: "/usr/bin")) == LaunchRequest(path: "/usr/bin"))
    }

    @Test func rejectsOtherURLs() throws {
        #expect(LaunchRequest(url: try #require(URL(string: "https://example.com/open?path=/x"))) == nil)
        #expect(LaunchRequest(url: try #require(URL(string: "meridian://close?path=/x"))) == nil)
        #expect(LaunchRequest(url: try #require(URL(string: "meridian://open"))) == nil)
        #expect(LaunchRequest(url: try #require(URL(string: "meridian://open?path="))) == nil)
    }

    @Test func decodesLaunchArguments() {
        #expect(LaunchRequest(arguments: ["Meridian", "--project", "/x"]) == LaunchRequest(path: "/x"))
        #expect(LaunchRequest(arguments: ["Meridian", "--new-window", "--project", "/x"])
                == LaunchRequest(path: "/x", newWindow: true))
        #expect(LaunchRequest(arguments: ["Meridian"]) == nil)
        #expect(LaunchRequest(arguments: ["Meridian", "--project"]) == nil)
    }
}
