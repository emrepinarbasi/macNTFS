import XCTest
@testable import MacNTFSCore

final class OwnedEjectPlanTests: XCTestCase {
    func testSameUUIDReplacementInstanceDoesNotCloseOldSiblingEngines() {
        let old = MountRequest(bsdName: "disk4s1", identity: "same", mediaRegistryID: 100)
        let current = MountRequest(bsdName: "disk4s1", identity: "same", mediaRegistryID: 200)
        XCTAssertThrowsError(try OwnedEjectPlan.select(current, leases: [OwnedEjectLease(request: old, uid: 501)], uid: 501))
    }
    private let first = MountRequest(bsdName: "disk4s1", identity: "a")
    private let second = MountRequest(bsdName: "disk4s2", identity: "b")
    func testAllSiblingEnginesAreSelectedButOtherDisksAreUntouched() throws {
        let leases = [first, second, MountRequest(bsdName: "disk5s1", identity: "other")].map { OwnedEjectLease(request: $0, uid: 501) }
        XCTAssertEqual(try OwnedEjectPlan.select(first, leases: leases, uid: 501), [first, second])
    }
    func testAnotherUsersSiblingPreventsAnyTeardown() {
        let leases = [OwnedEjectLease(request: first, uid: 501), OwnedEjectLease(request: second, uid: 502)]
        XCTAssertThrowsError(try OwnedEjectPlan.select(first, leases: leases, uid: 501)) { XCTAssertEqual($0 as? MountFailure, .unsafeDevice) }
    }
    func testReusedPartitionNameIsRejected() {
        let leases = [OwnedEjectLease(request: first, uid: 501)]
        XCTAssertThrowsError(try OwnedEjectPlan.select(MountRequest(bsdName: "disk4s1", identity: "new"), leases: leases, uid: 501))
    }
    func testPhysicalEjectRemainsBlockedUntilEverySiblingClaimIsReleased() throws {
        var ledger = ClaimLedger(); try ledger.reserve(first); try ledger.reserve(second)
        XCTAssertTrue(ledger.blocksEject(of: "disk4")); XCTAssertFalse(ledger.blocksEject(of: "disk5"))
        ledger.release(first.identity); XCTAssertTrue(ledger.blocksEject(of: "disk4"))
        ledger.release(second.identity); XCTAssertFalse(ledger.blocksEject(of: "disk4"))
    }
}
