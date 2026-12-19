import Foundation

public enum RuntimeLocation {
    /// Accept the official installer layout or the legacy in-bundle layout.
    /// This is only a path allowlist; ownership and vendor signature remain mandatory.
    public static func allowed(_ canonicalURL: URL) -> Bool {
        let path = canonicalURL.standardizedFileURL.path
        return path == "/usr/local/lib/libfuse.2.dylib"
            || path.hasPrefix("/Library/Filesystems/macfuse.fs/")
    }
}
