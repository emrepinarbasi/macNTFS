import Foundation

/// Ordered setup instructions for the desktop. A UI state is never mount authority.
public enum WriteSetup: String, Codable, Sendable {
    case unsupported, driverMissing, driverMismatch, vfsApproval, fsKitApproval, bootRegistration
    case signingRequired, protectedInstall, authorizeHelper, approveHelper
    case loginRegistration, loginApproval, missingComponents
    case checking, validationRequired, blocked, ready

    public var complete: Bool { self == .ready || self == .validationRequired }
    public var phase: Int {
        switch self {
        case .unsupported, .signingRequired, .missingComponents, .protectedInstall: return 1
        case .loginRegistration, .loginApproval: return 2
        case .driverMissing, .driverMismatch, .vfsApproval, .fsKitApproval, .bootRegistration: return 3
        case .authorizeHelper, .approveHelper, .checking, .blocked: return 4
        case .ready, .validationRequired: return 5
        }
    }

    public static let installedPath = "/Library/Application Support/MacNTFS/MacNTFS.app"
    // SMAppService may set argv[0] to a relative BundleProgram. Resolve the
    // running image with the kernel, independent of argv and the working directory.
    public static func helperBundlePath() -> String? {
        var path = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(getpid(), &path, UInt32(path.count))
        guard length > 0, Int(length) < path.count else { return nil }
        return containingApp(executable: String(cString: path))
    }

    static func containingApp(executable: String) -> String? {
        let suffix = "/Contents/Library/HelperTools/org.macntfs.MountHelper"
        guard executable.hasPrefix("/"), executable.hasSuffix(suffix),
              (executable as NSString).standardizingPath == executable else { return nil }
        let bundle = String(executable.dropLast(suffix.count))
        guard bundle.hasSuffix(".app") else { return nil }
        return bundle
    }

    public static func evaluate(backend: MacFUSEBackend?, version: String?, active: Bool,
                                signed: Bool, protected: Bool, registered: Bool, pending: Bool,
                                reply: MountOutcome?, completeBundle: Bool = true, loginEnabled: Bool = true,
                                loginPending: Bool = false, bootRegistered: Bool = false) -> Self {
        guard let backend else { return .unsupported }
        guard signed else { return .signingRequired }
        guard completeBundle else { return .missingComponents }
        guard protected else { return .protectedInstall }
        if loginPending { return .loginApproval }
        guard loginEnabled else { return .loginRegistration }
        guard let version else { return .driverMissing }
        guard version == MacFUSEBackend.requiredVersion else { return .driverMismatch }
        guard active else { return backend == .vfs ? .vfsApproval : .fsKitApproval }
        if backend == .vfs && !bootRegistered { return .bootRegistration }
        if pending { return .approveHelper }
        guard registered else { return .authorizeHelper }
        guard let reply else { return .checking }
        if reply.stage == .blocked && reply.failure == .validationRequired { return .validationRequired }
        return reply.stage == .waiting && reply.failure == nil ? .ready : .blocked
    }
}
