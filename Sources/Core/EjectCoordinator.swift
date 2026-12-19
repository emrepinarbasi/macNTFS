import Foundation

public struct EjectSnapshot: Equatable, Sendable {
    public let identity: String
    public let wholeRegistryID: UInt64
    public let externalPhysical: Bool
    public let mediaRegistryID: UInt64?
    public init(identity: String, wholeRegistryID: UInt64, externalPhysical: Bool, mediaRegistryID: UInt64? = nil) {
        self.identity = identity; self.wholeRegistryID = wholeRegistryID; self.externalPhysical = externalPhysical
        self.mediaRegistryID = mediaRegistryID
    }
}
public protocol EjectBackend: Sendable {
    func snapshot() async throws -> EjectSnapshot
    func unmountWholeNormally() async throws
    func ejectWhole() async throws
}
public enum EjectCoordinator {
    public static func run(_ volume: Volume, backend: any EjectBackend) async throws {
        guard volume.canEject, let identity = volume.identity else { throw MountFailure.unsafeDevice }
        guard !Task.isCancelled else { throw MountFailure.cancelled }
        let before = try await backend.snapshot()
        guard before.externalPhysical, before.wholeRegistryID != 0, before.identity == identity,
              before.mediaRegistryID == volume.mediaRegistryID else { throw MountFailure.identityChanged }
        try await backend.unmountWholeNormally()
        guard !Task.isCancelled else { throw MountFailure.cancelled }
        // Removal, replacement or a late callback cannot eject a disk that has
        // reused the BSD name after normal unmount began.
        let current = try await backend.snapshot()
        guard current == before else { throw MountFailure.identityChanged }
        guard !Task.isCancelled else { throw MountFailure.cancelled }
        try await backend.ejectWhole()
    }
}
