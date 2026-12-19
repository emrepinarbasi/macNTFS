import Foundation

public struct MountRequest: Codable, Equatable, Sendable {
    public let bsdName: String
    public let identity: String
    public let mediaRegistryID: UInt64?
    public init(bsdName: String, identity: String, mediaRegistryID: UInt64? = nil) {
        self.bsdName = bsdName; self.identity = identity; self.mediaRegistryID = mediaRegistryID
    }
}

public enum MountFailure: String, Error, Codable, Sendable {
    case busy, disabled, invalidRequest, identityChanged, unsafeDevice, foreignDriver
    case backendUnavailable, validationRequired, healthUnknown, dirty, hibernated, damaged
    case cancelled, stillMounted, verificationFailed, rollbackFailed, systemError
}

public enum MountStage: String, Codable, Sendable {
    case waiting, inspecting, checkingHealth, claiming, unmounting, rechecking, mounting
    case writable, alreadyWritable, restoringReadOnly, blocked, failed
}

public struct MountOutcome: Codable, Equatable, Sendable {
    public let stage: MountStage
    public let failure: MountFailure?
    public let restoredReadOnly: Bool
    public init(_ stage: MountStage, failure: MountFailure? = nil, restoredReadOnly: Bool = false) {
        self.stage = stage; self.failure = failure; self.restoredReadOnly = restoredReadOnly
    }
}

public protocol MountBackend: Sendable {
    func readiness() async throws
    func readiness(for request: MountRequest) async throws
    func inspect(_ request: MountRequest) async throws -> Volume
    func health(_ request: MountRequest) async throws -> NTFSHealth
    func claim(_ request: MountRequest) async throws
    /// Release only after safe teardown. Successful owned mounts retain their
    /// claim until normal unmount; failed rollback must also retain it.
    func release(_ request: MountRequest) async
    func unmount(_ request: MountRequest) async throws
    func mount(_ request: MountRequest) async throws
    func verify(_ request: MountRequest) async throws -> Bool
    /// Must stop the owned engine and confirm the target is unmounted before returning.
    func stopOwnedEngine(_ request: MountRequest) async throws
    /// Must force read-only, never simply call default DADiskMount.
    func restoreReadOnly(_ request: MountRequest) async throws
}

public extension MountBackend {
    func readiness(for request: MountRequest) async throws { try await readiness() }
}

/// One serialized disk handover at a time. Dependencies are tested with deterministic backends.
public actor MountCoordinator {
    private let backend: any MountBackend
    private var active: MountRequest?
    private var cancelled = false
    private var enabled = true
    private var operationCancellation: OperationCancellation?

    public init(backend: any MountBackend) { self.backend = backend }
    public func setEnabled(_ value: Bool) { enabled = value; if !value { cancelled = true } }
    public func cancel(_ identity: String) { if active?.identity == identity { cancelled = true } }

    private func checkCancellation() throws {
        if cancelled || !enabled || Task.isCancelled || operationCancellation?.isCancelled == true { throw MountFailure.cancelled }
    }

    private func snapshot(_ request: MountRequest) async throws -> Volume {
        let volume = try await backend.inspect(request)
        guard volume.bsdName == request.bsdName, volume.identity == request.identity,
              volume.mediaRegistryID == request.mediaRegistryID else { throw MountFailure.identityChanged }
        return volume
    }

    private func inspect(_ request: MountRequest) async throws -> Volume {
        let volume = try await snapshot(request)
        guard volume.isNTFS, volume.canEject else { throw MountFailure.unsafeDevice }
        return volume
    }

    private func checkHealth(_ request: MountRequest) async throws {
        switch try await backend.health(request) {
        case .clean: break
        case .unknown: throw MountFailure.healthUnknown
        case .dirty: throw MountFailure.dirty
        case .hibernated: throw MountFailure.hibernated
        case .damaged: throw MountFailure.damaged
        }
    }

    public func run(_ request: MountRequest, cancellation: OperationCancellation? = nil) async -> MountOutcome {
        guard enabled else { return MountOutcome(.blocked, failure: .disabled) }
        guard active == nil else { return MountOutcome(.blocked, failure: .busy) }
        guard Volume.isValidPartition(request.bsdName), !request.identity.isEmpty,
              request.identity.utf8.count <= 100 else { return MountOutcome(.blocked, failure: .invalidRequest) }
        active = request; cancelled = false; operationCancellation = cancellation
        defer { active = nil; operationCancellation = nil }
        var claimed = false
        var unmounted = false
        var started = false
        var originallyMounted = false
        var outcome: MountOutcome
        do {
            try checkCancellation()
            try await backend.readiness(for: request)
            try checkCancellation()
            let before = try await inspect(request)
            if before.access == .readWrite {
                outcome = MountOutcome(.alreadyWritable)
            } else {
                // Automatic handover is limited to Apple's ntfs mount. Never displace another vendor.
                if before.mountPath != nil && (before.access != .readOnly || before.fileSystem.lowercased() != "ntfs") {
                    throw MountFailure.foreignDriver
                }
                originallyMounted = before.mountPath != nil
                try await checkHealth(request)
                try checkCancellation()
                try await backend.claim(request); claimed = true
                let current = try await inspect(request)
                guard current.mountPath == before.mountPath, current.access == before.access else {
                    throw MountFailure.stillMounted
                }
                if originallyMounted {
                    try await backend.unmount(request)
                    unmounted = true
                }
                try checkCancellation()
                let detached = try await inspect(request)
                guard detached.mountPath == nil, detached.access == .unmounted else { throw MountFailure.stillMounted }
                // Health is re-read after exclusive claim and unmount; earlier answers are not reused.
                try await checkHealth(request)
                try checkCancellation()
                let final = try await inspect(request)
                guard final.mountPath == nil, final.access == .unmounted else { throw MountFailure.stillMounted }
                started = true
                try await backend.mount(request)
                try checkCancellation()
                let verified = try await backend.verify(request)
                try checkCancellation()
                guard verified else { throw MountFailure.verificationFailed }
                outcome = MountOutcome(.writable)
            }
        } catch {
            var failure = (error as? MountFailure) ?? .systemError
            var restored = false
            if started || (unmounted && originallyMounted) {
                do {
                    // A failed health check, timeout or cancellation can never trigger a default RW mount.
                    _ = try await snapshot(request)
                    if started { try await backend.stopOwnedEngine(request) }
                    let detached = try await snapshot(request)
                    guard detached.mountPath == nil, detached.access == .unmounted else { throw MountFailure.rollbackFailed }
                    if originallyMounted { try await backend.restoreReadOnly(request); restored = true }
                } catch { failure = .rollbackFailed }
            }
            outcome = MountOutcome(.blocked, failure: failure, restoredReadOnly: restored)
        }
        if claimed && outcome.stage != .writable && outcome.failure != .rollbackFailed {
            await backend.release(request)
        }
        return outcome
    }
}

/// Event coalescing is scoped to stable identity, so metadata/space changes cannot remount repeatedly.
public struct AutomaticMountSchedule: Sendable {
    private var attempted: Set<String> = []
    public init() {}
    public mutating func candidates(_ volumes: [Volume], enabled: Bool) -> [MountRequest] {
        let present = Set(volumes.compactMap(\.identity))
        attempted.formIntersection(present)
        guard enabled else { return [] }
        return volumes.compactMap { volume in
            guard volume.isNTFS, volume.canEject, volume.access != .readWrite,
                  let identity = volume.identity, !attempted.contains(identity) else { return nil }
            attempted.insert(identity)
            return MountRequest(bsdName: volume.bsdName, identity: identity)
        }
    }
    public mutating func retry() { attempted.removeAll() }
}
