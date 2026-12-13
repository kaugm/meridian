// swift-tools-version:6.2
import PackageDescription

/// Libraries hold all logic and have no SwiftUI dependency (MeridianEditor is
/// AppKit only), so they stay unit-testable. Feature libraries never import
/// each other; the `Meridian` app target composes them (ARCHITECTURE §2).
let libraries = [
    "MeridianCore",
    "MeridianSyntax",
    "MeridianFormats",
    "MeridianEditor",
    "MeridianGit",
    "MeridianAWS",
    "MeridianTofu",
]

let package = Package(
    name: "Meridian",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Meridian", targets: ["Meridian"]),
        .executable(name: "mrd", targets: ["mrd"]),
    ],
    dependencies: [
        // `.meridian.toml` (ARCHITECTURE §6): small, pure Swift, Codable.
        .package(url: "https://github.com/dduan/TOMLDecoder.git", from: "0.4.5"),
        // The embedded terminal (ARCHITECTURE §6): proven in vtx. App target only.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
    ],
    targets: [
        .executableTarget(
            name: "Meridian",
            dependencies: libraries.map { .target(name: $0) }
                + [.product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        .executableTarget(
            name: "mrd",
            dependencies: ["MeridianCore"]
        ),
    ]
    + libraries.map { name in
        name == "MeridianCore"
            ? .target(name: name, dependencies: ["TOMLDecoder"])
            : .target(name: name)
    }
    + libraries.map { .testTarget(name: "\($0)Tests", dependencies: [.target(name: $0)]) },
    swiftLanguageModes: [.v6]
)
