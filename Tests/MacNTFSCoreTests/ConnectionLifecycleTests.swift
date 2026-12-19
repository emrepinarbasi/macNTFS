import XCTest
@testable import MacNTFSCore

final class ConnectionLifecycleTests: XCTestCase {
    func testCancellationBeforeRegistrationIsRemembered() throws {
        let client = ClientOperations(), id = UUID()
        client.cancel(id)
        XCTAssertTrue(try client.reserve(id).isCancelled)
    }
    func testLateCancellationNeverCancelsTheNextOperation() throws {
        let client = ClientOperations(), oldID = UUID(), nextID = UUID()
        let old = try client.reserve(oldID); client.finish(oldID, token: old)
        let next = try client.reserve(nextID)
        client.cancel(oldID)
        XCTAssertFalse(next.isCancelled)
    }
    func testDisconnectCancelsEveryInflightOperationAndRejectsNewOnes() throws {
        let client = ClientOperations()
        let first = try client.reserve(UUID()), second = try client.reserve(UUID())
        client.disconnect()
        XCTAssertTrue(first.isCancelled); XCTAssertTrue(second.isCancelled)
        XCTAssertThrowsError(try client.reserve(UUID())) { XCTAssertEqual($0 as? MountFailure, .backendUnavailable) }
    }
    func testOneConnectionCannotCancelAnotherConnectionsOperation() throws {
        let first = ClientOperations(), second = ClientOperations(), id = UUID()
        let token = try first.reserve(id)
        second.cancel(id)
        XCTAssertFalse(token.isCancelled)
        XCTAssertTrue(try second.reserve(id).isCancelled)
    }
    func testStaleCompletionCannotClearActiveToken() throws {
        let client = ClientOperations(), id = UUID()
        let token = try client.reserve(id)
        client.finish(id, token: OperationCancellation())
        XCTAssertThrowsError(try client.reserve(id))
        client.finish(id, token: token)
        XCTAssertNoThrow(try client.reserve(id))
    }
    func testExcessEarlyCancellationFailsClosed() throws {
        let client = ClientOperations(), token = try client.reserve(UUID())
        for _ in 0..<65 { client.cancel(UUID()) }
        XCTAssertTrue(token.isCancelled)
        XCTAssertThrowsError(try client.reserve(UUID()))
    }
    func testReusedBSDNameCannotAcquireAReplacementClaimEarly() throws {
        var ledger = ClaimLedger()
        try ledger.reserve(MountRequest(bsdName: "disk4s1", identity: "old"))
        XCTAssertThrowsError(try ledger.reserve(MountRequest(bsdName: "disk4s1", identity: "replacement")))
        ledger.release("unrelated")
        XCTAssertThrowsError(try ledger.reserve(MountRequest(bsdName: "disk4s1", identity: "replacement")))
        ledger.release("old")
        XCTAssertNoThrow(try ledger.reserve(MountRequest(bsdName: "disk4s1", identity: "replacement")))
    }
    func testIndependentDisksCanKeepClaimsSimultaneously() throws {
        var ledger = ClaimLedger()
        try ledger.reserve(MountRequest(bsdName: "disk4s1", identity: "a"))
        XCTAssertNoThrow(try ledger.reserve(MountRequest(bsdName: "disk5s1", identity: "b")))
        XCTAssertThrowsError(try ledger.reserve(MountRequest(bsdName: "disk6s1", identity: "a")))
    }
}
