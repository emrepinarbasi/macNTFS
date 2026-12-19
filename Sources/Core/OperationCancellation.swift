import Foundation

public final class OperationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// One authenticated connection owns these tokens. Cancellation may arrive
/// before its queued mount task starts; it never applies to another operation.
public final class ClientOperations: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [UUID: OperationCancellation] = [:]
    private var early: Set<UUID> = []
    private var disconnected = false
    public init() {}
    public func reserve(_ id: UUID) throws -> OperationCancellation {
        lock.lock(); defer { lock.unlock() }
        guard !disconnected else { throw MountFailure.backendUnavailable }
        guard active[id] == nil else { throw MountFailure.invalidRequest }
        guard active.count < 32 else { throw MountFailure.busy }
        let token = OperationCancellation()
        if early.remove(id) != nil { token.cancel() }
        active[id] = token
        return token
    }
    public func cancel(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard !disconnected else { return }
        if let token = active[id] { token.cancel() }
        else if early.count < 64 { early.insert(id) }
        else { disconnected = true; active.values.forEach { $0.cancel() }; early.removeAll() }
    }
    public func finish(_ id: UUID, token: OperationCancellation) {
        lock.lock(); defer { lock.unlock() }
        if active[id] === token { active.removeValue(forKey: id) }
    }
    public func disconnect() {
        lock.lock(); disconnected = true
        active.values.forEach { $0.cancel() }; early.removeAll()
        lock.unlock()
    }
}
