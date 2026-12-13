import AppKit

/// Namespace for the MeridianEditor library: the TextKit 2 code editor with
/// its gutter, editing commands and (Phase 04) folding and highlighting
/// bridge (ADR 0002).
///
/// The library is AppKit only and doesn't know about files, tabs or
/// settings: the app target wraps `CodeEditorView` in a representable and
/// feeds it an `EditorConfiguration`.
public enum MeridianEditor {
    /// The module's name, which the stub test checks so the target is linked and tested.
    public static let moduleName = "MeridianEditor"
}
