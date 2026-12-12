import Foundation
import MeridianCore

/// `mrd`: opens a folder in Meridian from a terminal, like `code .`.
///
/// It stays tiny and Foundation-only: it validates the folder, then hands a
/// `meridian://open?…` URL to `open -b dev.meridian.app`. LaunchServices
/// launches the app or delivers the URL to the running one, which opens a
/// window for the folder or focuses the one it already has (ARCHITECTURE §7).

// MARK: Output

/// Prints `message` to stderr and exits with `code`.
func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("mrd: \(message)\n".utf8))
    exit(code)
}

// MARK: Main

switch MrdArguments.parse(Array(CommandLine.arguments.dropFirst())) {
case .version:
    print("mrd \(MeridianVersion.string)")
case .help:
    print(MrdArguments.usage)
case .invalid(let message):
    fail("\(message)\n\n\(MrdArguments.usage)", code: 2)
case .open(let path, let newWindow):
    let canonical = ProjectRef.canonicalPath(path)
    guard ProjectRef.isDirectory(canonical) else {
        fail(FileManager.default.fileExists(atPath: canonical)
             ? "not a directory: \(path)"
             : "no such directory: \(path)")
    }
    let environment = ProcessInfo.processInfo.environment
    let request = LaunchRequest(
        path: canonical,
        newWindow: newWindow,
        callerPATH: environment["PATH"],
        awsVariableNames: environment.keys.filter { $0.hasPrefix("AWS_") }.sorted()
    )

    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-b", MeridianVersion.bundleIdentifier, request.url.absoluteString]
    open.standardError = FileHandle.nullDevice
    do {
        try open.run()
    } catch {
        fail("could not run /usr/bin/open: \(error.localizedDescription)")
    }
    open.waitUntilExit()
    if open.terminationStatus != 0 {
        fail("could not open Meridian. Is it installed? (./build-app.sh --install)")
    }
}
