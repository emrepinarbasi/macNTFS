import XCTest
@testable import MacNTFSCore

final class EngineSessionRegistryTests: XCTestCase {
    func testStopDuringReadinessPreventsLateLaunch() throws {
        var sessions = EngineSessionRegistry()
        let pending = try sessions.reserve("disk")
        sessions.cancelPreparation("disk")
        XCTAssertThrowsError(try sessions.activate(pending)) { XCTAssertEqual($0 as? MountFailure, .cancelled) }
        XCTAssertNil(sessions.phase(pending))
    }
    func testOldReadinessFailureCannotClearNewSession() throws {
        var sessions = EngineSessionRegistry()
        let old = try sessions.reserve("disk")
        sessions.cancelPreparation("disk")
        let replacement = try sessions.reserve("disk")
        sessions.finish(old)
        XCTAssertEqual(sessions.phase(replacement), .preparing)
        try sessions.activate(replacement)
        XCTAssertEqual(sessions.phase(replacement), .running)
        XCTAssertThrowsError(try sessions.activate(old))
    }
    func testBusyStopRemainsOwnedAndCanBeRetried() throws {
        var sessions = EngineSessionRegistry()
        let ticket = try sessions.reserve("disk"); try sessions.activate(ticket)
        XCTAssertTrue(sessions.beginStop(ticket))
        XCTAssertFalse(sessions.beginStop(ticket))
        XCTAssertThrowsError(try sessions.reserve("disk"))
        sessions.retryStop(ticket)
        XCTAssertTrue(sessions.beginStop(ticket))
        sessions.finish(ticket)
        XCTAssertNoThrow(try sessions.reserve("disk"))
    }
    func testPreparationCancellationCannotReleaseRunningEngine() throws {
        var sessions = EngineSessionRegistry()
        let ticket = try sessions.reserve("disk"); try sessions.activate(ticket)
        sessions.cancelPreparation("disk")
        XCTAssertEqual(sessions.phase(ticket), .running)
    }
    func testDifferentDisksHaveIndependentReservations() throws {
        var sessions = EngineSessionRegistry()
        let first = try sessions.reserve("a"), second = try sessions.reserve("b")
        sessions.cancelPreparation("a")
        try sessions.activate(second)
        XCTAssertNil(sessions.phase(first)); XCTAssertEqual(sessions.phase(second), .running)
    }
}
