import FSKit
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

extension MacFUSEBackend {
    @available(macOS 15.4, *)
    func availableToUser() async throws -> Bool {
        switch self {
        case .vfs:
            return Self.loadedVFSVersion == Self.requiredVersion
        case .fsKit:
            let modules = try await FSClient.shared.installedExtensions
            return modules.contains { $0.bundleIdentifier == "io.macfuse.app.fsmodule.macfuse-local" && $0.isEnabled }
        }
    }
}
