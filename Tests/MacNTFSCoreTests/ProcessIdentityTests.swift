import XCTest
import Darwin
@testable import MacNTFSCore

final class ProcessIdentityTests: XCTestCase {
    func testCurrentProcessStampIsStableAndNotExited() throws {
        let stamp = try ProcessIdentity.capture(getpid())
        XCTAssertEqual(stamp.uid, getuid())
        XCTAssertEqual(try ProcessIdentity.capture(getpid()), stamp)
        XCTAssertFalse(try stamp.hasExited())
    }
    func testExitedScratchChildCanBeObservedWithoutAnySignal() throws {
        let pipe = Pipe(), child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = ["-c", "import sys; sys.stdin.buffer.read(1)"]
        child.standardInput = pipe; child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run()
        let stamp = try ProcessIdentity.capture(child.processIdentifier)
        XCTAssertEqual(stamp.parentPID, UInt32(getpid()))
        XCTAssertFalse(try stamp.hasExited())
        try pipe.fileHandleForWriting.close(); child.waitUntilExit()
        XCTAssertTrue(try stamp.hasExited())
    }
    func testInvalidPIDIsNotAcceptedAsExitProof() {
        XCTAssertThrowsError(try ProcessIdentity.capture(-1))
        XCTAssertThrowsError(try ProcessIdentity.capture(0))
    }
    func testReusedPIDDoesNotReferToTheOldIncarnation() throws {
        let current = try ProcessIdentity.capture(getpid())
        let previous = ProcessIdentity(pid: current.pid, uid: current.uid, parentPID: current.parentPID,
                                       seconds: current.seconds - 1, microseconds: current.microseconds)
        XCTAssertTrue(try previous.hasExited())
        XCTAssertFalse(try current.hasExited())
    }
}
