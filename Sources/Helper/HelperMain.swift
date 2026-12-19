import Foundation
import DiskArbitration
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    private let team: String
    private let service: MountService
    init(team: String, service: MountService) { self.team = team; self.service = service }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Enforced by XPC against the peer's audit identity, not a PID or caller-supplied team ID.
        guard connection.effectiveUserIdentifier >= 501 else { return false }
        connection.setCodeSigningRequirement(HelperConnection.requirement(identifier: HelperConnection.appIdentifier, team: team))
        connection.exportedInterface = NSXPCInterface(with: MountHelperProtocol.self)
        connection.remoteObjectInterface = NSXPCInterface(with: UserEngineProtocol.self)
        let client = ClientSession(service: service, uid: connection.effectiveUserIdentifier, engine: UserEnginePeer(connection))
        connection.exportedObject = client
        connection.invalidationHandler = { [weak client] in client?.disconnect() }
        connection.interruptionHandler = { [weak client, weak connection] in client?.disconnect(); connection?.invalidate() }
        connection.resume()
        return true
    }
}

actor MountService {
    let backend: SystemMountBackend
    let coordinator: MountCoordinator
    init() throws {
        backend = try SystemMountBackend()
        coordinator = MountCoordinator(backend: backend)
    }
    func status() async -> Data {
        let failure: MountFailure?
        do { try await backend.readiness(); failure = nil }
        catch { failure = (error as? MountFailure) ?? .backendUnavailable }
        return (try? JSONEncoder().encode(MountOutcome(failure == nil ? .waiting : .blocked, failure: failure))) ?? Data()
    }
    func mount(_ data: Data, uid: uid_t, owner: UUID, engine: UserEnginePeer, operations: ClientOperations) async -> Data {
        guard data.count <= 2048, let command = try? JSONDecoder().decode(MountCommand.self, from: data) else {
            return (try? JSONEncoder().encode(MountOutcome(.blocked, failure: .invalidRequest))) ?? Data()
        }
        let request = command.request
        let token: OperationCancellation
        do { token = try operations.reserve(command.operationID) }
        catch { return (try? JSONEncoder().encode(MountOutcome(.blocked, failure: (error as? MountFailure) ?? .systemError))) ?? Data() }
        defer { operations.finish(command.operationID, token: token) }
        guard !token.isCancelled else { return (try? JSONEncoder().encode(MountOutcome(.blocked, failure: .cancelled))) ?? Data() }
        // UID is authenticated by the XPC connection, never included in the request payload.
        guard await backend.acceptUser(uid, owner: owner, engine: engine) else {
            return (try? JSONEncoder().encode(MountOutcome(.blocked, failure: .busy))) ?? Data()
        }
        let outcome = await coordinator.run(request, cancellation: token)
        await backend.endUser()
        return (try? JSONEncoder().encode(outcome)) ?? Data()
    }
    func unmountOwned(_ data: Data, uid: uid_t, operations: ClientOperations) async -> Data {
        var result = MountOutcome(.blocked, failure: .invalidRequest)
        if data.count <= 2048, let command = try? JSONDecoder().decode(MountCommand.self, from: data) {
            let request = command.request
            if Volume.isValidPartition(request.bsdName), !request.identity.isEmpty, request.identity.utf8.count <= 100 {
                do {
                    let token = try operations.reserve(command.operationID)
                    defer { operations.finish(command.operationID, token: token) }
                    guard !token.isCancelled else { throw MountFailure.cancelled }
                    try await backend.unmountOwned(request, uid: uid)
                    result = MountOutcome(.waiting)
                } catch { result = MountOutcome(.blocked, failure: (error as? MountFailure) ?? .systemError) }
            }
        }
        return (try? JSONEncoder().encode(result)) ?? Data()
    }
    func disconnected(_ owner: UUID) async { await backend.clientDisconnected(owner) }
}

final class ClientSession: NSObject, MountHelperProtocol {
    private let service: MountService
    private let uid: uid_t
    private let engine: UserEnginePeer
    private let owner = UUID()
    private let operations = ClientOperations()
    init(service: MountService, uid: uid_t, engine: UserEnginePeer) { self.service = service; self.uid = uid; self.engine = engine }
    func status(reply: @escaping (Data) -> Void) { Task { reply(await service.status()) } }
    func mount(_ request: Data, reply: @escaping (Data) -> Void) { Task { reply(await service.mount(request, uid: uid, owner: owner, engine: engine, operations: operations)) } }
    func unmountOwned(_ request: Data, reply: @escaping (Data) -> Void) { Task { reply(await service.unmountOwned(request, uid: uid, operations: operations)) } }
    func cancel(_ operationID: String, reply: @escaping () -> Void) {
        if let id = UUID(uuidString: operationID) { operations.cancel(id) }
        reply()
    }
    func disconnect() { operations.disconnect(); Task { await service.disconnected(owner) } }
}

@main struct HelperMain {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            print("MountHelper 1.0; protectedLocation=\(WriteSetup.helperBundlePath() == WriteSetup.installedPath); signedTeam=\(HelperConnection.ownTeam() ?? "none"); privileged=\(geteuid() == 0)")
            return
        }
        // Development/ad hoc builds cannot expose a privileged service.
        guard geteuid() == 0, let team = HelperConnection.ownTeam(),
              let service = try? MountService() else { exit(78) }
        let delegate = HelperDelegate(team: team, service: service)
        let listener = NSXPCListener(machServiceName: HelperConnection.serviceName)
        listener.delegate = delegate
        listener.resume()
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await service.backend.reapUnmounted()
            }
        }
        withExtendedLifetime((delegate, listener)) { RunLoop.main.run() }
    }
}
