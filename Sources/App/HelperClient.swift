import Foundation
import ServiceManagement
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

@MainActor final class HelperClient {
    private var connection: NSXPCConnection?
    private var peer: MountHelperPeer?
    private var generation: UUID?
    private let userEngine = UserEngineService()
    var installed: Bool { SMAppService.daemon(plistName: HelperConnection.daemonPlist).status == .enabled }
    var needsApproval: Bool { SMAppService.daemon(plistName: HelperConnection.daemonPlist).status == .requiresApproval }
    var signed: Bool { HelperConnection.ownTeam() != nil }

    func register() throws {
        guard signed, SetupActions.installed else { throw MountFailure.backendUnavailable }
        try SMAppService.daemon(plistName: HelperConnection.daemonPlist).register()
    }

    private func connect() throws -> MountHelperPeer {
        guard installed, SetupActions.installed, let team = HelperConnection.ownTeam() else { throw MountFailure.backendUnavailable }
        if let peer { return peer }
        let generation = UUID()
        let connection = NSXPCConnection(machServiceName: HelperConnection.serviceName, options: .privileged)
        connection.setCodeSigningRequirement(HelperConnection.requirement(identifier: HelperConnection.serviceName, team: team))
        connection.remoteObjectInterface = NSXPCInterface(with: MountHelperProtocol.self)
        connection.exportedInterface = NSXPCInterface(with: UserEngineProtocol.self)
        connection.exportedObject = userEngine
        let peer = MountHelperPeer(connection)
        connection.invalidationHandler = { [weak self, weak peer] in
            peer?.disconnect()
            Task { @MainActor [weak self] in self?.discard(generation) }
        }
        connection.interruptionHandler = { [weak self, weak peer, weak connection] in
            peer?.disconnect(); connection?.invalidate()
            Task { @MainActor [weak self] in self?.discard(generation) }
        }
        self.generation = generation
        self.peer = peer
        connection.resume()
        self.connection = connection
        return peer
    }

    private func discard(_ generation: UUID) {
        guard self.generation == generation else { return }
        connection = nil; peer = nil; self.generation = nil
    }

    deinit { peer?.disconnect(); connection?.invalidate() }

    func status() async -> MountOutcome {
        guard installed, signed, SetupActions.installed else { return MountOutcome(.blocked, failure: .backendUnavailable) }
        guard #available(macOS 15.4, *) else { return MountOutcome(.blocked, failure: .backendUnavailable) }
        do {
            guard let backend = MacFUSEBackend.current, try await backend.availableToUser() else {
                return MountOutcome(.blocked, failure: .backendUnavailable)
            }
            return try await call(request: nil)
        } catch { return MountOutcome(.blocked, failure: (error as? MountFailure) ?? .backendUnavailable) }
    }

    func mount(_ request: MountRequest) async -> MountOutcome {
        do { return try await call(request: request) }
        catch { return MountOutcome(.blocked, failure: (error as? MountFailure) ?? .systemError) }
    }
    func mergedVolumes(_ volumes: [Volume]) async -> [Volume] {
        OwnedMountSnapshot.merge(volumes, owned: await userEngine.snapshots())
    }
    func unmountOwned(_ request: MountRequest) async -> MountOutcome {
        do { return try await call(request: request, unmountOwned: true) }
        catch { return MountOutcome(.blocked, failure: (error as? MountFailure) ?? .systemError) }
    }

    func cancel(_ identity: String) {
        peer?.cancel(identity)
    }

    private func call(request: MountRequest?, unmountOwned: Bool = false) async throws -> MountOutcome {
        let peer = try connect()
        if let request {
            if unmountOwned { return try await peer.unmountOwned(request) }
            return try await peer.mount(request)
        }
        return try await peer.status()
    }
}
