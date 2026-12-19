import XCTest
import MacNTFSCore
import MacNTFSIPC

private final class MountFixture: NSObject, MountHelperProtocol {
    private let lock = NSLock()
    private var hold = false
    private var commands: [MountCommand] = []
    private var cancelled: [String] = []
    private var replies: [(Data) -> Void] = []
    var received: (() -> Void)?
    var cancelledReply: (() -> Void)?
    func holding(_ value: Bool) { lock.lock(); hold = value; lock.unlock() }
    func observed() -> ([MountCommand], [String]) { lock.lock(); defer { lock.unlock() }; return (commands, cancelled) }
    func status(reply: @escaping (Data) -> Void) { reply(try! JSONEncoder().encode(MountOutcome(.waiting))) }
    func mount(_ request: Data, reply: @escaping (Data) -> Void) {
        guard let command = try? JSONDecoder().decode(MountCommand.self, from: request) else { reply(Data()); return }
        lock.lock(); commands.append(command); let held = hold
        if held { replies.append(reply) }; lock.unlock()
        received?()
        if !held { reply(try! JSONEncoder().encode(MountOutcome(.writable))) }
    }
    func unmountOwned(_ request: Data, reply: @escaping (Data) -> Void) { reply(try! JSONEncoder().encode(MountOutcome(.waiting))) }
    func cancel(_ operationID: String, reply: @escaping () -> Void) {
        lock.lock(); cancelled.append(operationID); lock.unlock()
        cancelledReply?(); reply()
    }
    func releaseHeld() {
        lock.lock(); let waiting = replies; replies.removeAll(); lock.unlock()
        let bytes = try! JSONEncoder().encode(MountOutcome(.writable))
        waiting.forEach { $0(bytes) }
    }
}

private final class MountTransport: NSObject, NSXPCListenerDelegate {
    let service = MountFixture()
    let listener = NSXPCListener.anonymous()
    var connection: NSXPCConnection!
    var peer: MountHelperPeer!
    private let lock = NSLock()
    private var accepted: [NSXPCConnection] = []
    init(timeout: TimeInterval = 0.2) {
        super.init()
        listener.delegate = self; listener.resume()
        connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: MountHelperProtocol.self)
        peer = MountHelperPeer(connection, statusTimeout: timeout, operationTimeout: timeout)
        connection.resume()
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid(), connection.processIdentifier == getpid() else { return false }
        connection.exportedInterface = NSXPCInterface(with: MountHelperProtocol.self)
        connection.exportedObject = service
        lock.lock(); accepted.append(connection); lock.unlock()
        connection.resume(); return true
    }
    func close() {
        peer.disconnect(); connection.invalidate(); listener.invalidate()
        lock.lock(); let connections = accepted; accepted.removeAll(); lock.unlock()
        connections.forEach { $0.invalidate() }
    }
}

final class MountHelperPeerTests: XCTestCase {
    private let request = MountRequest(bsdName: "disk1s1", identity: "scratch-only")
    func testSuccessfulCallDoesNotSendCancellationWhenOldDeadlineFires() async throws {
        let fixture = MountTransport(timeout: 0.05); defer { fixture.close() }
        let result = try await fixture.peer.mount(request)
        XCTAssertEqual(result.stage, .writable)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertTrue(fixture.service.observed().1.isEmpty)
    }
    func testOldDeadlineCannotCancelNewOperationForSameDisk() async throws {
        let fixture = MountTransport(timeout: 0.25); defer { fixture.close() }
        _ = try await fixture.peer.mount(request)
        try await Task.sleep(nanoseconds: 150_000_000)
        fixture.service.holding(true)
        let received = expectation(description: "second mount")
        fixture.service.received = { received.fulfill() }
        let request = self.request
        let task = Task { try await fixture.peer.mount(request) }
        await fulfillment(of: [received], timeout: 1)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(fixture.service.observed().1.isEmpty)
        fixture.service.releaseHeld()
        let result = try await task.value; XCTAssertEqual(result.stage, .writable)
        let commands = fixture.service.observed().0
        XCTAssertEqual(commands.count, 2)
        XCTAssertNotEqual(commands[0].operationID, commands[1].operationID)
    }
    func testTimeoutCancelsExactlyItsOperationAndIgnoresLateReply() async throws {
        let fixture = MountTransport(timeout: 0.05); defer { fixture.close() }
        fixture.service.holding(true)
        let cancelled = expectation(description: "cancelled")
        fixture.service.cancelledReply = { cancelled.fulfill() }
        do { _ = try await fixture.peer.mount(request); XCTFail("Timeout accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .systemError) }
        await fulfillment(of: [cancelled], timeout: 1)
        let (commands, ids) = fixture.service.observed()
        XCTAssertEqual(ids, [commands[0].operationID.uuidString])
        fixture.service.releaseHeld()
    }
    func testTaskCancellationCancelsRemoteOperation() async {
        let fixture = MountTransport(timeout: 5); defer { fixture.close() }
        fixture.service.holding(true)
        let received = expectation(description: "received"), cancelled = expectation(description: "cancelled")
        fixture.service.received = { received.fulfill() }; fixture.service.cancelledReply = { cancelled.fulfill() }
        let request = self.request
        let task = Task { try await fixture.peer.mount(request) }
        await fulfillment(of: [received], timeout: 1)
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled task accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .cancelled) }
        await fulfillment(of: [cancelled], timeout: 1)
        fixture.service.releaseHeld()
    }
    func testAlreadyCancelledTaskDoesNotSendMount() async {
        let fixture = MountTransport(); defer { fixture.close() }
        let request = self.request
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await fixture.peer.mount(request)
        }
        do { _ = try await task.value; XCTFail("Pre-cancelled task accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .cancelled) }
        XCTAssertTrue(fixture.service.observed().0.isEmpty)
    }
    func testDisconnectFailsInflightAndFreshConnectionCanRetry() async throws {
        let old = MountTransport(timeout: 5); defer { old.close() }
        old.service.holding(true)
        let received = expectation(description: "received"); old.service.received = { received.fulfill() }
        let request = self.request
        let task = Task { try await old.peer.mount(request) }
        await fulfillment(of: [received], timeout: 1)
        old.close()
        do { _ = try await task.value; XCTFail("Disconnected operation accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .backendUnavailable) }
        let fresh = MountTransport(); defer { fresh.close() }
        let result = try await fresh.peer.mount(request); XCTAssertEqual(result.stage, .writable)
    }
}
