import XCTest
import Darwin
import MacNTFSCore
import MacNTFSIPC

// This listener exists only in the test target, in the current user's process.
// It neither registers a Mach service nor relaxes production signing checks.
private final class TransportFixture: NSObject, NSXPCListenerDelegate {
    let listener: NSXPCListener
    let connection: NSXPCConnection
    let peer: UserEnginePeer
    private let service: UserEngineProtocol
    private let lock = NSLock()
    private var accepted: [NSXPCConnection] = []
    init(service: UserEngineProtocol, callback: UserEngineProtocol? = nil) {
        self.service = service
        listener = .anonymous()
        connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        peer = UserEnginePeer(connection)
        super.init()
        listener.delegate = self
        listener.resume()
        connection.remoteObjectInterface = NSXPCInterface(with: UserEngineProtocol.self)
        if let callback {
            connection.exportedInterface = NSXPCInterface(with: UserEngineProtocol.self)
            connection.exportedObject = callback
        }
        connection.resume()
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid(), connection.processIdentifier == getpid() else { return false }
        connection.exportedInterface = NSXPCInterface(with: UserEngineProtocol.self)
        connection.exportedObject = service
        if let bridge = service as? ReverseFixtureService {
            connection.remoteObjectInterface = NSXPCInterface(with: UserEngineProtocol.self)
            bridge.bind(UserEnginePeer(connection))
        }
        lock.lock(); accepted.append(connection); lock.unlock()
        connection.resume()
        return true
    }
    func close() {
        connection.invalidate(); listener.invalidate()
        lock.lock(); let connections = accepted; accepted.removeAll(); lock.unlock()
        connections.forEach { $0.invalidate() }
    }
}

private final class ReverseFixtureService: NSObject, UserEngineProtocol {
    private let lock = NSLock()
    private var peer: UserEnginePeer?
    func bind(_ value: UserEnginePeer) { lock.lock(); peer = value; lock.unlock() }
    private func current() -> UserEnginePeer? { lock.lock(); defer { lock.unlock() }; return peer }
    func launch(_ request: Data, device: FileHandle, mountPoint: String, reply: @escaping (Data) -> Void) {
        Task {
            defer { try? device.close() }
            do {
                let request = try JSONDecoder().decode(MountRequest.self, from: request)
                guard let peer = current() else { throw MountFailure.backendUnavailable }
                let result = try await peer.launch(request, descriptor: device, point: mountPoint)
                reply(try JSONEncoder().encode(result))
            } catch { reply(Data()) }
        }
    }
    func running(_ identity: String, reply: @escaping (Data) -> Void) { reply(Data()) }
    func stopUnmounted(_ identity: String, reply: @escaping (Data) -> Void) { reply(Data()) }
}

private final class SilentFixtureService: NSObject, UserEngineProtocol {
    private let lock = NSLock()
    private var pending: [(Data) -> Void] = []
    private func retain(_ reply: @escaping (Data) -> Void) { lock.lock(); pending.append(reply); lock.unlock() }
    func launch(_ request: Data, device: FileHandle, mountPoint: String, reply: @escaping (Data) -> Void) {
        try? device.close(); retain(reply)
    }
    func running(_ identity: String, reply: @escaping (Data) -> Void) { retain(reply) }
    func stopUnmounted(_ identity: String, reply: @escaping (Data) -> Void) { retain(reply) }
}

private final class FixtureService: NSObject, UserEngineProtocol {
    let response: Data
    let receive: ((Data, FileHandle, String) -> Void)?
    init(response: Data, receive: ((Data, FileHandle, String) -> Void)? = nil) {
        self.response = response; self.receive = receive
    }
    func launch(_ request: Data, device: FileHandle, mountPoint: String, reply: @escaping (Data) -> Void) {
        receive?(request, device, mountPoint)
        try? device.close()
        reply(response)
    }
    func running(_ identity: String, reply: @escaping (Data) -> Void) { reply(response) }
    func stopUnmounted(_ identity: String, reply: @escaping (Data) -> Void) { reply(response) }
}

final class UserEngineTransportTests: XCTestCase {
    private func encoded(_ running: Bool = true, _ succeeded: Bool = true) throws -> Data {
        try JSONEncoder().encode(UserEngineReply(running: running, succeeded: succeeded))
    }
    func testActualXPCTransfersReadOnlyCapabilityWithoutClosingSender() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("scratch")
        let content = Data("MacNTFS capability \u{2713}".utf8)
        try content.write(to: path)
        let sender = try FileHandle(forReadingFrom: path)
        defer { try? sender.close() }
        let request = MountRequest(bsdName: "disk1s1", identity: "scratch-only")
        let service = FixtureService(response: try encoded()) { data, receiver, point in
            XCTAssertEqual(try? JSONDecoder().decode(MountRequest.self, from: data), request)
            XCTAssertEqual(point, directory.path)
            XCTAssertEqual(fcntl(receiver.fileDescriptor, F_GETFL) & O_ACCMODE, O_RDONLY)
            XCTAssertEqual(try? receiver.readToEnd(), content)
            var byte: UInt8 = 0
            XCTAssertEqual(Darwin.write(receiver.fileDescriptor, &byte, 1), -1)
        }
        let fixture = TransportFixture(service: service)
        defer { fixture.close() }
        let reply = try await fixture.peer.launch(request, descriptor: sender, point: directory.path)
        XCTAssertTrue(reply.running); XCTAssertTrue(reply.succeeded)
        XCTAssertGreaterThanOrEqual(fcntl(sender.fileDescriptor, F_GETFD), 0)
        XCTAssertEqual(try Data(contentsOf: path), content)
    }
    func testNotRunningIsAValidSuccessfulReply() async throws {
        let fixture = TransportFixture(service: FixtureService(response: try encoded(false)))
        defer { fixture.close() }
        let reply = try await fixture.peer.stop("scratch")
        XCTAssertFalse(reply.running); XCTAssertTrue(reply.succeeded)
    }
    func testReverseXPCTransferFeedsNativeChildAndPreservesSender() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("input"), output = directory.appendingPathComponent("output")
        let content = Data("reverse XPC to native FD 3".utf8)
        try content.write(to: path)
        let sender = try FileHandle(forReadingFrom: path)
        defer { try? sender.close() }
        let callback = FixtureService(response: try encoded()) { _, descriptor, _ in
            do {
                let child = try UserEngineProcess(executable: URL(fileURLWithPath: "/usr/bin/python3"), descriptor: descriptor.fileDescriptor,
                    arguments: ["-c", "import os,sys; open(sys.argv[1],'wb').write(os.read(3,128))", output.path],
                    environment: ["PATH": "/usr/bin:/bin", "MACNTFS_DEVICE_FD": "3"])
                let deadline = Date().addingTimeInterval(5)
                while child.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                if child.isRunning { child.terminateUnmounted(); XCTFail("Scratch reader did not exit") }
                XCTAssertEqual(child.exitStatus, 0)
            } catch { XCTFail("Native child launch failed: \(error)") }
        }
        let fixture = TransportFixture(service: ReverseFixtureService(), callback: callback)
        defer { fixture.close() }
        let result = try await fixture.peer.launch(MountRequest(bsdName: "disk1s1", identity: "scratch-only"),
                                                   descriptor: sender, point: directory.path)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(try Data(contentsOf: output), content)
        XCTAssertEqual(try Data(contentsOf: path), content)
        XCTAssertGreaterThanOrEqual(fcntl(sender.fileDescriptor, F_GETFD), 0)
    }
    func testSilentPeerTimesOutInsteadOfHanging() async {
        let fixture = TransportFixture(service: SilentFixtureService())
        defer { fixture.close() }
        let start = Date()
        do { _ = try await fixture.peer.running("scratch"); XCTFail("Silent peer accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .backendUnavailable) }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 9)
        XCTAssertLessThan(Date().timeIntervalSince(start), 15)
    }
    func testFailedPeerReplyCannotCountAsRunning() async throws {
        let fixture = TransportFixture(service: FixtureService(response: try encoded(true, false)))
        defer { fixture.close() }
        do { _ = try await fixture.peer.running("scratch"); XCTFail("Failed acknowledgement accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .backendUnavailable) }
    }
    func testMalformedReplyIsRejected() async throws {
        let fixture = TransportFixture(service: FixtureService(response: Data("{}".utf8)))
        defer { fixture.close() }
        do { _ = try await fixture.peer.running("scratch"); XCTFail("Malformed reply accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .systemError) }
    }
    func testOversizedReplyIsRejected() async throws {
        let fixture = TransportFixture(service: FixtureService(response: Data(repeating: 0, count: 2049)))
        defer { fixture.close() }
        do { _ = try await fixture.peer.running("scratch"); XCTFail("Oversized reply accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .systemError) }
    }
    func testInvalidatedConnectionFailsClosed() async throws {
        let fixture = TransportFixture(service: FixtureService(response: try encoded()))
        fixture.close()
        do { _ = try await fixture.peer.running("scratch"); XCTFail("Invalidated connection accepted") }
        catch { XCTAssertEqual(error as? MountFailure, .backendUnavailable) }
    }
}
