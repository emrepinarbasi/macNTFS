import XCTest
@testable import MacNTFSCore

final class PowerHotplugLifecycleTests: XCTestCase {
    func testDuplicateSleepNotificationDoesNotChangeEpochTwice() {
        var schedule = AutomaticMountLifecycle()
        schedule.sleep(); let generation = schedule.powerGeneration
        schedule.sleep(); XCTAssertEqual(schedule.powerGeneration, generation)
    }
    func testDuplicateWakeNotificationCannotInvalidateNewActiveOperation() throws {
        var schedule = ready([volume()]); schedule.sleep(); schedule.wake()
        schedule.observe([volume()]); schedule.backend(true, generation: schedule.powerGeneration)
        let ticket = try XCTUnwrap(schedule.next(now: 0)), generation = schedule.powerGeneration
        schedule.wake()
        XCTAssertEqual(schedule.powerGeneration, generation); XCTAssertTrue(schedule.isCurrent(ticket))
        XCTAssertTrue(schedule.complete(ticket, outcome: MountOutcome(.writable), now: 0))
        XCTAssertNil(schedule.next(now: 1))
    }
    private func volume(_ bsd: String = "disk4s1", _ identity: String = "a", mode: AccessMode = .readOnly) -> Volume {
        Volume(bsdName: bsd, name: identity, fileSystem: "ntfs", mountPath: mode == .unmounted ? nil : "/Volumes/" + identity,
               capacity: 100, available: nil, isInternal: false, isPhysical: true, access: mode, identity: identity,
               mediaRegistryID: bsd.utf8.reduce(100) { $0 + UInt64($1) })
    }
    private func ready(_ volumes: [Volume]) -> AutomaticMountLifecycle {
        var schedule = AutomaticMountLifecycle(); schedule.observe(volumes)
        schedule.backend(true, generation: schedule.powerGeneration); return schedule
    }
    private func instance(_ registryID: UInt64?) -> Volume {
        Volume(bsdName: "disk4s1", name: "a", fileSystem: "ntfs", mountPath: nil, capacity: 100,
               available: nil, isInternal: false, isPhysical: true, access: .unmounted, identity: "a", mediaRegistryID: registryID)
    }
    func testNewKernelInstanceInvalidatesSameUUIDAndBSDWithoutRemovalCallback() throws {
        var schedule = ready([instance(100)])
        let old = try XCTUnwrap(schedule.next(now: 0))
        schedule.observe([instance(200)])
        XCTAssertNil(schedule.attachmentID(for: old.request)); XCTAssertFalse(schedule.isCurrent(old))
        XCTAssertFalse(schedule.complete(old, outcome: MountOutcome(.writable), now: 0))
        XCTAssertEqual(schedule.next(now: 0)?.request.mediaRegistryID, 200)
    }
    func testLateRemovalOfOldKernelInstanceCannotRemoveReplacement() {
        var schedule = ready([instance(200)])
        schedule.detach(bsd: "disk4s1", identity: "a", mediaRegistryID: 100)
        XCTAssertEqual(schedule.next(now: 0)?.request.mediaRegistryID, 200)
    }
    func testUnknownKernelInstanceIsNotConsumedAsAnAttempt() {
        var schedule = ready([instance(nil)])
        XCTAssertNil(schedule.next(now: 0))
        schedule.observe([instance(100)]); XCTAssertNotNil(schedule.next(now: 0))
    }
    func testManualRetryDuringActiveCallCannotDuplicateSuccessfulAttempt() throws {
        var schedule = ready([volume()]); let ticket = try XCTUnwrap(schedule.next(now: 0))
        schedule.retry(); schedule.complete(ticket, outcome: MountOutcome(.writable), now: 0)
        XCTAssertNil(schedule.next(now: 1))
    }
    func testOnlyStartedDiskIsConsumedFromMultipleDiskQueue() throws {
        var schedule = ready([volume(), volume("disk5s1", "b")])
        let first = try XCTUnwrap(schedule.next(now: 0))
        XCTAssertNil(schedule.next(now: 0))
        XCTAssertTrue(schedule.complete(first, outcome: MountOutcome(.writable), now: 0))
        XCTAssertEqual(schedule.next(now: 0)?.request.identity, "b")
    }
    func testWakeWaitsForBothFreshDiscoveryAndBackend() {
        var schedule = ready([volume()]); schedule.sleep(); schedule.wake()
        XCTAssertNil(schedule.next(now: 0))
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertNil(schedule.next(now: 0))
        schedule.observe([volume()]); XCTAssertNotNil(schedule.next(now: 0))
    }
    func testDiscoveryBeforeBackendAlsoCannotStartEarly() {
        var schedule = ready([volume()]); schedule.sleep(); schedule.wake()
        schedule.observe([volume()]); XCTAssertNil(schedule.next(now: 0))
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertNotNil(schedule.next(now: 0))
    }
    func testPreSleepBackendReplyCannotApproveOrOverwriteWakeState() {
        var schedule = ready([volume()]); let previous = schedule.powerGeneration
        schedule.sleep(); schedule.wake(); schedule.observe([volume()])
        XCTAssertFalse(schedule.backend(true, generation: previous)); XCTAssertFalse(schedule.ready)
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertFalse(schedule.backend(false, generation: previous)); XCTAssertTrue(schedule.ready)
    }
    func testSleepInvalidatesLateMountResultAndResumesPendingDisk() throws {
        let a = volume(), b = volume("disk5s1", "b")
        var schedule = ready([a, b]); let first = try XCTUnwrap(schedule.next(now: 0))
        schedule.sleep(); XCTAssertNil(schedule.next(now: 0))
        XCTAssertFalse(schedule.complete(first, outcome: MountOutcome(.writable), now: 0))
        schedule.wake(); schedule.observe([volume(mode: .readWrite), b])
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertEqual(schedule.next(now: 0)?.request.identity, "b")
    }
    func testWakeWhileOldCancellationIsPendingCannotStartSecondOperation() throws {
        var schedule = ready([volume()]); let old = try XCTUnwrap(schedule.next(now: 0))
        schedule.sleep(); schedule.wake(); schedule.observe([volume()])
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertNil(schedule.next(now: 0))
        XCTAssertFalse(schedule.complete(old, outcome: MountOutcome(.blocked, failure: .cancelled), now: 0))
        let next = try XCTUnwrap(schedule.next(now: 0)); XCTAssertNotEqual(next.operationID, old.operationID)
    }
    func testRapidReattachSameBSDAndUUIDRejectsOldResultWithoutEmptySnapshot() throws {
        let disk = volume(); var schedule = ready([disk])
        let old = try XCTUnwrap(schedule.next(now: 0)), attachment = try XCTUnwrap(schedule.attachmentID(for: old.request))
        schedule.detach(bsd: disk.bsdName, identity: disk.identity); schedule.observe([disk])
        XCTAssertFalse(schedule.isCurrent(old))
        XCTAssertTrue(schedule.hasReplacement(for: old.request, attachment: attachment))
        XCTAssertFalse(schedule.complete(old, outcome: MountOutcome(.writable), now: 0))
        XCTAssertNotEqual(schedule.next(now: 0)?.operationID, old.operationID)
    }
    func testReattachWithNewBSDDoesNotPublishOldBSDResult() throws {
        var schedule = ready([volume()]); let old = try XCTUnwrap(schedule.next(now: 0))
        schedule.observe([volume("disk7s1", "a")])
        XCTAssertFalse(schedule.complete(old, outcome: MountOutcome(.writable), now: 0))
        XCTAssertEqual(schedule.next(now: 0)?.request.bsdName, "disk7s1")
    }
    func testDifferentDiskReusingBSDDoesNotReceivePreviousResult() throws {
        var schedule = ready([volume()]); let old = try XCTUnwrap(schedule.next(now: 0))
        schedule.observe([volume("disk4s1", "replacement")])
        XCTAssertFalse(schedule.complete(old, outcome: MountOutcome(.blocked, failure: .dirty), now: 0))
        XCTAssertEqual(schedule.next(now: 0)?.request.identity, "replacement")
    }
    func testOneBusyDiskDoesNotStarveOtherDisks() throws {
        var schedule = ready([volume(), volume("disk5s1", "b")])
        let a = try XCTUnwrap(schedule.next(now: 0))
        schedule.complete(a, outcome: MountOutcome(.blocked, failure: .busy), now: 0)
        let b = try XCTUnwrap(schedule.next(now: 0)); XCTAssertEqual(b.request.identity, "b")
        schedule.complete(b, outcome: MountOutcome(.writable), now: 0)
        XCTAssertNil(schedule.next(now: 0)); XCTAssertEqual(schedule.nextDelay(now: 0), 1)
        XCTAssertEqual(schedule.next(now: 1)?.request.identity, "a")
    }
    func testTransientRetriesAreBoundedAndBackedOff() throws {
        var schedule = ready([volume()])
        for time: TimeInterval in [0, 1, 4, 12] {
            let ticket = try XCTUnwrap(schedule.next(now: time))
            schedule.complete(ticket, outcome: MountOutcome(.blocked, failure: .busy), now: time)
            XCTAssertNil(schedule.next(now: time))
        }
        XCTAssertNil(schedule.next(now: 1000)); XCTAssertNil(schedule.nextDelay(now: 1000))
    }
    func testDefinitiveHealthOrRollbackFailureDoesNotAutoRetry() throws {
        for failure in [MountFailure.dirty, .hibernated, .damaged, .rollbackFailed, .verificationFailed] {
            var schedule = ready([volume()]); let ticket = try XCTUnwrap(schedule.next(now: 0))
            schedule.complete(ticket, outcome: MountOutcome(.blocked, failure: failure), now: 0)
            XCTAssertNil(schedule.next(now: 1000))
        }
    }
    func testConnectionFailureRequiresNewBackendCheckBeforeRetry() throws {
        var schedule = ready([volume()]); let ticket = try XCTUnwrap(schedule.next(now: 0))
        schedule.complete(ticket, outcome: MountOutcome(.blocked, failure: .backendUnavailable), now: 0)
        XCTAssertNil(schedule.next(now: 2))
        schedule.backend(true, generation: schedule.powerGeneration)
        XCTAssertNotNil(schedule.next(now: 2))
    }
    func testEjectSuppressionSurvivesWakeAndOnlyReattachClearsIt() {
        let a = volume(), sibling = volume("disk4s2", "sibling"), b = volume("disk5s1", "b")
        var schedule = ready([a, sibling, b]); schedule.suppressEject(of: a)
        schedule.sleep(); schedule.wake(); schedule.observe([a, sibling, b])
        schedule.backend(true, generation: schedule.powerGeneration)
        let next = schedule.next(now: 0); XCTAssertEqual(next?.request.identity, "b")
        if let next { schedule.complete(next, outcome: MountOutcome(.writable), now: 0) }
        XCTAssertNil(schedule.next(now: 0))
        schedule.detach(bsd: a.bsdName, identity: a.identity); schedule.observe([a, sibling, b])
        XCTAssertEqual(schedule.next(now: 0)?.request.identity, "a")
    }
    func testDuplicateIdentitiesAreBlockedWithoutBlockingUnrelatedDisk() throws {
        var schedule = ready([volume(), volume("disk5s1", "a"), volume("disk6s1", "b")])
        let b = try XCTUnwrap(schedule.next(now: 0)); XCTAssertEqual(b.request.identity, "b")
        schedule.complete(b, outcome: MountOutcome(.writable), now: 0); XCTAssertNil(schedule.next(now: 0))
        schedule.observe([volume(), volume("disk6s1", "b")]); XCTAssertEqual(schedule.next(now: 0)?.request.identity, "a")
    }
    func testMetadataRefreshDoesNotResetAttemptOrAttachment() throws {
        var schedule = ready([volume()]); let ticket = try XCTUnwrap(schedule.next(now: 0))
        let id = schedule.attachmentID(for: ticket.request)
        schedule.observe([volume()]); XCTAssertTrue(schedule.isCurrent(ticket))
        schedule.complete(ticket, outcome: MountOutcome(.writable), now: 0)
        schedule.observe([volume()]); XCTAssertNil(schedule.next(now: 100))
        XCTAssertEqual(schedule.attachmentID(for: ticket.request), id)
    }
    func testUnknownAccessIsNotConsumedAsAnAttempt() {
        var schedule = ready([volume(mode: .unknown)]); XCTAssertNil(schedule.next(now: 0))
        schedule.observe([volume()]); XCTAssertNotNil(schedule.next(now: 0))
    }
}
