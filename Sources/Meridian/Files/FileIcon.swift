import AppKit
import SwiftUI

/// The small icon left of a name in the Files tree and the editor's tabs.
///
/// Folders are plain outline folders, closed or open, drawn here as
/// template images so they take the tree's secondary text colour, in the
/// quiet line style of Claude's file pane. Files keep a coloured icon for
/// their type: SVGs from the Material Icon Theme (MIT, licence in
/// `Resources/FileIcons/LICENSE`), copied into the app bundle by
/// `build-app.sh`. A file type is picked by exact name first (`Dockerfile`,
/// `.gitignore`), then by extension. Outside the bundle (a bare `swift
/// build` run) the file icons are missing and an SF Symbol stands in.
@MainActor
enum FileIcon {
    /// The icon's side, in points.
    static let size: CGFloat = 16

    private static var cache: [String: NSImage] = [:]

    /// The icon for a file or folder named `name`.
    static func image(for name: String, isDirectory: Bool, isExpanded: Bool = false) -> NSImage {
        if isDirectory { return isExpanded ? openFolder : folder }
        let icon = iconName(for: name)
        if let cached = cache[icon] { return cached }
        let image = bundled(icon) ?? fallback()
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

    private static func fallback() -> NSImage {
        let image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        return image
    }

    // MARK: Folders

    /// A closed folder: a rounded body with a tab at the top left.
    private static let folder = folderImage(open: false)
    /// An open folder: the back with its tab, and the front panel tipped
    /// forward.
    private static let openFolder = folderImage(open: true)

    /// Draws a folder on a 16-point grid (y down) as a template image, with
    /// a 1.25-point stroke to match the SF Symbols beside it.
    private static func folderImage(open: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let s = rect.width / 16
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
            let path = NSBezierPath()
            path.lineWidth = 1.25 * s
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            if open {
                // The back: down the left side, over the tab, to the top right.
                path.move(to: p(2.5, 12))
                path.line(to: p(2.5, 4.5))
                path.curve(to: p(3.5, 3.5), controlPoint1: p(2.5, 3.95), controlPoint2: p(2.95, 3.5))
                path.line(to: p(6.25, 3.5))
                path.line(to: p(7.75, 5))
                path.line(to: p(11.5, 5))
                path.curve(to: p(12.5, 6), controlPoint1: p(12.05, 5), controlPoint2: p(12.5, 5.45))
                path.line(to: p(12.5, 7.25))
                // The front panel, tipped forward.
                path.move(to: p(2.5, 12))
                path.line(to: p(4.6, 7.9))
                path.curve(to: p(5.5, 7.25), controlPoint1: p(4.75, 7.5), controlPoint2: p(5.1, 7.25))
                path.line(to: p(14, 7.25))
                path.curve(to: p(14.45, 7.95), controlPoint1: p(14.4, 7.25), controlPoint2: p(14.6, 7.6))
                path.line(to: p(12.75, 12))
                path.curve(to: p(11.85, 12.5), controlPoint1: p(12.6, 12.3), controlPoint2: p(12.25, 12.5))
                path.line(to: p(3, 12.5))
                path.curve(to: p(2.5, 12), controlPoint1: p(2.7, 12.5), controlPoint2: p(2.5, 12.3))
            } else {
                path.move(to: p(2.5, 4.5))
                path.curve(to: p(3.5, 3.5), controlPoint1: p(2.5, 3.95), controlPoint2: p(2.95, 3.5))
                path.line(to: p(6.25, 3.5))
                path.line(to: p(7.75, 5))
                path.line(to: p(12.5, 5))
                path.curve(to: p(13.5, 6), controlPoint1: p(13.05, 5), controlPoint2: p(13.5, 5.45))
                path.line(to: p(13.5, 11.5))
                path.curve(to: p(12.5, 12.5), controlPoint1: p(13.5, 12.05), controlPoint2: p(13.05, 12.5))
                path.line(to: p(3.5, 12.5))
                path.curve(to: p(2.5, 11.5), controlPoint1: p(2.95, 12.5), controlPoint2: p(2.5, 12.05))
                path.close()
            }
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = open ? "Open folder" : "Folder"
        return image
    }
}

/// A file's type icon in SwiftUI (the editor's tabs, Favorites).
struct FileIconView: View {
    let name: String
    var isDirectory = false
    /// The icon's square; the editor's tabs, being larger than tree rows,
    /// pass a bigger one.
    var size: CGFloat = FileIcon.size - 2

    var body: some View {
        let image = FileIcon.image(for: name, isDirectory: isDirectory)
        Image(nsImage: image)
            .resizable()
            .renderingMode(image.isTemplate ? .template : .original)
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}
