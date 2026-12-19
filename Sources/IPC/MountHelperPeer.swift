import Foundation
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

/// Uses an externally authenticated XPC connection; tests supply only anonymous
/// current-user fixtures. No production signing or installation gate lives here.
public final class MountHelperPeer: @unchecked Sendable {
    private let connection: NSXPCConnection
    private let statusTimeout: TimeInterval
    private let operationTimeout: TimeInterval
    private let lock = NSLock()
    private var pending: [UUID: (identity: String?, call: MountCall)] = [:]
    private var disconnected = false
    public init(_ connection: NSXPCConnection, statusTimeout: TimeInterval = 8, operationTimeout: TimeInterval = 120) {
        self.connection = connection; self.statusTimeout = statusTimeout; self.operationTimeout = operationTimeout
    }
    public func status() async throws -> MountOutcome { try await call(nil, unmount: false) }
    public func mount(_ request: MountRequest) async throws -> MountOutcome { try await call(request, unmount: false) }
    public func unmountOwned(_ request: MountRequest) async throws -> MountOutcome { try await call(request, unmount: true) }
    public func cancel(_ identity: String) {
        lock.lock(); let calls = pending.values.filter { $0.identity == identity }.map(\.call); lock.unlock()
        calls.forEach { $0.cancel() }
    }
    public func disconnect() {
        lock.lock(); disconnected = true; let calls = pending.values.map(\.call); lock.unlock()
        calls.forEach { $0.failConnection() }
    }
    private func add(_ id: UUID, request: MountRequest?, call: MountCall) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !disconnected else { return false }
        pending[id] = (request?.identity, call); return true
    }
    private func remove(_ id: UUID) { lock.lock(); pending.removeValue(forKey: id); lock.unlock() }
    private func call(_ request: MountRequest?, unmount: Bool) async throws -> MountOutcome {
        let id = UUID()
        let call = MountCall { [connection] in
            guard request != nil else { return }
            (connection.remoteObjectProxy as? MountHelperProtocol)?.cancel(id.uuidString, reply: {})
        }
        guard add(id, request: request, call: call) else { throw MountFailure.backendUnavailable }
        defer { remove(id) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard call.install(continuation) else { return }
                guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in call.failConnection() }) as? MountHelperProtocol else {
                    call.failConnection(); return
                }
                let handle: (Data) -> Void = { data in
                    guard data.count <= 65536, let value = try? JSONDecoder().decode(MountOutcome.self, from: data) else {
                        call.finish(.failure(MountFailure.systemError)); return
                    }
                    call.finish(.success(value))
                }
                guard call.beginSend() else { return }
                if let request {
                    do {
                        let data = try JSONEncoder().encode(MountCommand(operationID: id, request: request))
                        if unmount { proxy.unmountOwned(data, reply: handle) }
                        else { proxy.mount(data, reply: handle) }
                    } catch { call.finish(.failure(error)) }
                } else { proxy.status(reply: handle) }
                call.endSend()
                DispatchQueue.global().asyncAfter(deadline: .now() + (request == nil ? statusTimeout : operationTimeout)) {
                    call.timeout(cancelRemote: request != nil)
                }
            }
        } onCancel: { call.cancel() }
    }
}

/// Atomic reply ownership also owns cancellation side effects. A completed
/// call's old deadline can never send cancellation for a subsequent mount.
private final class MountCall: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<MountOutcome, Error>?
    private var result: Result<MountOutcome, Error>?
    private var sending = false
    private var sent = false
    private var cancelAfterSend = false
    private let cancelRemote: () -> Void
    init(cancelRemote: @escaping () -> Void) { self.cancelRemote = cancelRemote }
    func install(_ value: CheckedContinuation<MountOutcome, Error>) -> Bool {
        lock.lock()
        if let result { lock.unlock(); value.resume(with: result); return false }
        continuation = value; lock.unlock(); return true
    }
    func beginSend() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard result == nil else { return false }; sending = true; return true
    }
    func endSend() {
        lock.lock(); sending = false; sent = true; let cancel = cancelAfterSend; cancelAfterSend = false; lock.unlock()
        if cancel { cancelRemote() }
    }
    func finish(_ result: Result<MountOutcome, Error>, cancel: Bool = false) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let value = continuation; continuation = nil
        let sendCancel = cancel && sent
        if cancel && sending { cancelAfterSend = true }
        lock.unlock()
        if sendCancel { cancelRemote() }
        value?.resume(with: result)
    }
    func cancel() { finish(.failure(MountFailure.cancelled), cancel: true) }
    func timeout(cancelRemote: Bool) { finish(.failure(MountFailure.systemError), cancel: cancelRemote) }
    func failConnection() { finish(.failure(MountFailure.backendUnavailable)) }
}
