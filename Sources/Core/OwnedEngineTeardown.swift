import Foundation

public enum OwnedMountState: Sendable { case absent, owned, foreign, unknown }
public protocol OwnedEngineTeardownBackend: Sendable {
    func state() async throws -> OwnedMountState
    func unmountNormally() async throws
    func stopUnmountedEngine() async throws -> Bool
}

public enum OwnedEngineTeardown {
    /// Release a claim only after this returns. Device removal does not justify
    /// killing a mounted engine, trusting a missing peer or touching a replacement disk.
    public static func stop(_ backend: any OwnedEngineTeardownBackend) async throws {
        switch try await backend.state() {
        case .owned: try await backend.unmountNormally()
        case .absent: break
        case .foreign, .unknown: throw MountFailure.rollbackFailed
        }
        guard try await backend.state() == .absent else { throw MountFailure.rollbackFailed }
        guard try await backend.stopUnmountedEngine() else { throw MountFailure.rollbackFailed }
        guard try await backend.state() == .absent else { throw MountFailure.rollbackFailed }
    }
}
