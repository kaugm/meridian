import AppKit
import SwiftUI

/// The small coloured icon for a file's type, shown left of its name in the
/// Files tree and in the editor's tabs.
///
/// The icons are SVGs from the Material Icon Theme (MIT, licence in
/// `Resources/FileIcons/LICENSE`), copied into the app bundle by
/// `build-app.sh`. A file type is picked by exact name first (`Dockerfile`,
/// `.gitignore`), then by extension. Outside the bundle (a bare `swift
/// build` run) the icons are missing and an SF Symbol stands in.
@MainActor
enum FileIcon {
    /// The icon's side, in points.
    static let size: CGFloat = 16

    private static var cache: [String: NSImage] = [:]

    /// The icon for a file or folder named `name`.
    static func image(for name: String, isDirectory: Bool, isExpanded: Bool = false) -> NSImage {
        let icon = isDirectory ? (isExpanded ? "folder-open" : "folder") : iconName(for: name)
        if let cached = cache[icon] { return cached }
        let image = bundled(icon) ?? fallback(isDirectory: isDirectory, isExpanded: isExpanded)
        cache[icon] = image
        return image
    }

    /// The bundled icon's name (without `.svg`) for a file named `name`.
    static func iconName(for name: String) -> String {
        let lower = name.lowercased()
        if let exact = byName[lower] { return exact }
        if lower.hasPrefix("dockerfile") || lower.hasPrefix("docker-compose") || lower.hasPrefix("compose.") { return "docker" }
        if lower.hasPrefix("readme") { return "readme" }
        if lower.hasPrefix("license") || lower.hasPrefix("licence") || lower.hasPrefix("copying") { return "certificate" }
        if lower.hasPrefix(".env") { return "settings" }
        return byExtension[(lower as NSString).pathExtension] ?? "file"
    }

    private static let byName: [String: String] = [
        "makefile": "makefile", "gnumakefile": "makefile",
        ".gitignore": "git", ".gitattributes": "git", ".gitmodules": "git", ".gitkeep": "git",
        ".editorconfig": "editorconfig",
        ".terraform.lock.hcl": "lock", "package-lock.json": "lock", "package.resolved": "lock",
        "flake.nix": "nix",
    ]

    private static let byExtension: [String: String] = [
        "tf": "terraform", "tfvars": "terraform", "tfstate": "terraform", "tofu": "opentofu", "hcl": "hcl",
        "yaml": "yaml", "yml": "yaml", "json": "json", "jsonc": "json", "toml": "toml",
        "md": "markdown", "markdown": "markdown", "txt": "document", "log": "log",
        "sh": "console", "bash": "console", "zsh": "console", "fish": "console", "ps1": "powershell",
        "dockerfile": "docker", "mk": "makefile",
        "swift": "swift", "js": "javascript", "mjs": "javascript", "cjs": "javascript",
        "ts": "typescript", "mts": "typescript", "py": "python", "go": "go", "rb": "ruby",
        "rs": "rust", "java": "java", "nix": "nix",
        "xml": "xml", "plist": "xml", "html": "html", "htm": "html", "css": "css", "svg": "svg",
        "png": "image", "jpg": "image", "jpeg": "image", "gif": "image", "webp": "image",
        "ico": "image", "icns": "image", "heic": "image",
        "lock": "lock", "pem": "key", "key": "key", "crt": "certificate", "cer": "certificate",
        "conf": "settings", "cfg": "settings", "ini": "settings", "env": "settings",
    ]

    private static func bundled(_ icon: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: icon, withExtension: "svg", subdirectory: "FileIcons"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: size, height: size)
        return image
    }

    private static func fallback(isDirectory: Bool, isExpanded: Bool) -> NSImage {
        let symbol = isDirectory ? (isExpanded ? "folder.fill" : "folder") : "doc.text"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        return image
    }
}

/// A file's type icon in SwiftUI (the editor's tabs, Favorites).
struct FileIconView: View {
    let name: String
    var isDirectory = false

    var body: some View {
        let image = FileIcon.image(for: name, isDirectory: isDirectory)
        Image(nsImage: image)
            .resizable()
            .renderingMode(image.isTemplate ? .template : .original)
            .scaledToFit()
            .frame(width: FileIcon.size - 2, height: FileIcon.size - 2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}
