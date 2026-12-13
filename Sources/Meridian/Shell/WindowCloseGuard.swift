import AppKit

/// Lets a project window ask before it closes (unsaved changes).
///
/// SwiftUI has no "should close" hook for a `WindowGroup` window, and it
/// owns the window's delegate. This object takes the delegate's place and
/// forwards everything it doesn't handle to SwiftUI's original delegate, so
/// SwiftUI's own bookkeeping keeps working; only `windowShouldClose` is
/// answered here first.
@MainActor
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    /// Read by the Objective-C forwarding methods, which aren't isolated;
    /// AppKit only calls them on the main thread, and it never changes.
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?
    private let shouldClose: (NSWindow) -> Bool

    private init(original: (any NSWindowDelegate)?, shouldClose: @escaping (NSWindow) -> Bool) {
        self.original = original
        self.shouldClose = shouldClose
    }

    /// Installs a guard on `window`. The caller keeps the returned object
    /// alive (a window holds its delegate weakly).
    static func install(on window: NSWindow, shouldClose: @escaping (NSWindow) -> Bool) -> WindowCloseGuard {
        let guardian = WindowCloseGuard(original: window.delegate, shouldClose: shouldClose)
        window.delegate = guardian
        return guardian
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose(sender) else { return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    // MARK: Forwarding

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : nil
    }
}
