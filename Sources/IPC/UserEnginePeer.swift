import Foundation
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

/// The reverse proxy belongs to the already authenticated desktop connection.
public final class UserEnginePeer: @unchecked Sendable {
    private let connection: NSXPCConnection
    public init(_ connection: NSXPCConnection) { self.connection = connection }
    public var clientPID: Int32 { connection.processIdentifier }
    public func launch(_ request: MountRequest, descriptor: FileHandle, point: String) async throws -> UserEngineReply {
        let data = try JSONEncoder().encode(request)
        return try await call { $0.launch(data, device: descriptor, mountPoint: point, reply: $1) }
    }
    public func running(_ identity: String) async throws -> UserEngineReply {
        try await call { $0.running(identity, reply: $1) }
    }
    public func stop(_ identity: String) async throws -> UserEngineReply {
        try await call { $0.stopUnmounted(identity, reply: $1) }
    }
    private func call(_ send: @escaping (UserEngineProtocol, @escaping (Data) -> Void) -> Void) async throws -> UserEngineReply {
        try await withCheckedThrowingContinuation { continuation in
            let reply = PeerReply(continuation)
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in reply.finish(.failure(MountFailure.backendUnavailable)) }) as? UserEngineProtocol else {
                reply.finish(.failure(MountFailure.backendUnavailable)); return
            }
            send(proxy) { data in
                guard data.count <= 2048, let value = try? JSONDecoder().decode(UserEngineReply.self, from: data) else {
                    reply.finish(.failure(MountFailure.systemError)); return
                }
                guard value.succeeded else {
                    reply.finish(.failure(MountFailure.backendUnavailable)); return
                }
                reply.finish(.success(value))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                reply.finish(.failure(MountFailure.backendUnavailable))
            }
        }
    }
}

private final class PeerReply: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UserEngineReply, Error>?
    init(_ continuation: CheckedContinuation<UserEngineReply, Error>) { self.continuation = continuation }
    func finish(_ result: Result<UserEngineReply, Error>) {
        lock.lock(); let value = continuation; continuation = nil; lock.unlock()
        value?.resume(with: result)
    }
}
