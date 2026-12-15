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
    "MeridianLint",
]

/// SwiftTreeSitter and one product per grammar (ADR 0003). Their own query
/// files are not used: `MeridianSyntax` carries its own, so no resource
/// bundles need to ship inside the app.
let syntaxDependencies: [Target.Dependency] = [
    .product(name: "SwiftTreeSitter", package: "SwiftTreeSitter"),
    .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
    .product(name: "TreeSitterYAML", package: "tree-sitter-yaml"),
    .product(name: "TreeSitterHCL", package: "tree-sitter-hcl"),
    .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
    .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown"),
    .product(name: "TreeSitterDockerfile", package: "tree-sitter-dockerfile"),
    .product(name: "TreeSitterTOML", package: "tree-sitter-toml"),
    .product(name: "TreeSitterPython", package: "tree-sitter-python"),
    .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
    .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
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
        // Highlighting (ARCHITECTURE §6, ADR 0003): tree-sitter and the
        // grammars Meridian ships. MeridianSyntax only.
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter", from: "0.25.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-json", from: "0.24.8"),
        // Exactly 0.7.0: from 0.7.1 its manifest adds `src/scanner.c` only if
        // `FileManager` finds it relative to the working directory, which is
        // not the package's when SwiftPM reads it, so the scanner is dropped
        // and linking fails.
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-yaml", exact: "0.7.0"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-hcl", from: "1.2.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-bash", from: "0.25.1"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown", from: "0.5.4"),
        .package(url: "https://github.com/camdencheek/tree-sitter-dockerfile", from: "0.2.0"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-toml", from: "0.7.0"),
        // Python and JavaScript are pinned for the same reason as YAML: from
        // 0.25.0 their manifests add `src/scanner.c` only if `FileManager`
        // finds it, which it doesn't when SwiftPM reads a dependency.
        .package(url: "https://github.com/tree-sitter/tree-sitter-python", exact: "0.23.6"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", exact: "0.23.1"),
        // Swift's main branch doesn't commit the generated parser; these
        // tags do. Its parser.c is 22 MB, so a clean build takes longer.
        .package(url: "https://github.com/alex-pinkus/tree-sitter-swift", exact: "0.7.4-with-generated-files"),
        // YAML validation (ARCHITECTURE §6, ADR 0003): libyaml's exact
        // positions, multi-document streams and duplicate keys. Used to
        // check and read YAML, never to write it. MeridianFormats only.
        .package(url: "https://github.com/jpsim/Yams", from: "5.1.0"),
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
        switch name {
        case "MeridianCore": .target(name: name, dependencies: ["TOMLDecoder"])
        case "MeridianSyntax": .target(name: name, dependencies: syntaxDependencies)
        // Runs git through `Exec` (ADR 0004). Core is the base library,
        // not a feature library, so this keeps features apart.
        case "MeridianGit": .target(name: name, dependencies: ["MeridianCore"])
        // Diagnostics use Core's `Diagnostic`, shared with tofu validate.
        case "MeridianFormats": .target(name: name, dependencies: [
            "MeridianCore", .product(name: "Yams", package: "Yams"),
        ])
        // Reads `tofu show -json` into Formats' lazy JSON DOM and runs tofu
        // through Core's `Exec`. Formats is a shared base library like
        // Core, not a feature, so feature libraries still stay apart.
        case "MeridianTofu": .target(name: name, dependencies: ["MeridianCore", "MeridianFormats"])
        // Runs linters through Core's `Exec` and turns their reports into
        // Core's `Diagnostic` (ADR 0031).
        case "MeridianLint": .target(name: name, dependencies: ["MeridianCore"])
        default: .target(name: name)
        }
    }
    + libraries.map { name in
        // The YAML re-indent golden files and the tofu state fixtures are
        // read through `#filePath`, not shipped as resources.
        .testTarget(name: "\(name)Tests", dependencies: [.target(name: name)],
                    exclude: ["MeridianFormats": ["Golden"], "MeridianTofu": ["Fixtures"]][name] ?? [])
    },
    swiftLanguageModes: [.v6]
)
