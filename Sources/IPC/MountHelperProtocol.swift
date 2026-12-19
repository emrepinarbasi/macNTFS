import Foundation
import Security
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

public enum HelperConnection {
    public static let serviceName = "org.macntfs.MountHelper"
    public static let appIdentifier = "org.macntfs.MacNTFS"
    public static let daemonPlist = "org.macntfs.MountHelper.plist"

    public static func ownTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var developerID: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" as CFString, [], &developerID) == errSecSuccess,
              let developerID, SecCodeCheckValidity(code, [], developerID) == errSecSuccess else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any],
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { return nil }
        return team
    }

    public static func requirement(identifier: String, team: String) -> String {
        "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

@objc public protocol MountHelperProtocol {
    /// Bounded Codable commands contain a device name, stable identity and operation UUID.
    func status(reply: @escaping (Data) -> Void)
    func mount(_ request: Data, reply: @escaping (Data) -> Void)
    func unmountOwned(_ request: Data, reply: @escaping (Data) -> Void)
    func cancel(_ operationID: String, reply: @escaping () -> Void)
}

public struct MountCommand: Codable, Sendable {
    public let operationID: UUID
    public let request: MountRequest
    public init(operationID: UUID = UUID(), request: MountRequest) {
        self.operationID = operationID; self.request = request
    }
}

/// Reverse calls use the same mutually authenticated connection. FileHandle
/// transfers the already-open capability via XPC, never a path-opening command.
@objc public protocol UserEngineProtocol {
    func launch(_ request: Data, device: FileHandle, mountPoint: String, reply: @escaping (Data) -> Void)
    func running(_ identity: String, reply: @escaping (Data) -> Void)
    func stopUnmounted(_ identity: String, reply: @escaping (Data) -> Void)
}

public struct UserEngineReply: Codable, Sendable {
    public let running: Bool
    public let succeeded: Bool
    public let pid: Int32?
    public init(running: Bool, succeeded: Bool, pid: Int32? = nil) { self.running = running; self.succeeded = succeeded; self.pid = pid }
}
