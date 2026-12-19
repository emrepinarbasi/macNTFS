import XCTest
@testable import MacNTFSCore

private let request = MountRequest(bsdName: "disk4s1", identity: "media:test-id")
private actor TestBackend: MountBackend {
    var calls: [String] = []
    var mounted: Bool
    var writable = false
    var engineStarted = false
    var inspectCount = 0
    let healthStates: [NTFSHealth]
    var healthIndex = 0
    let fail: String?
    let kind: String
    let changedAt: Int?
    let mediaChangedAt: Int?
    let pauseUnmount: Bool
    let pauseVerify: Bool
    var reached: CheckedContinuation<Void, Never>?
    var resumeUnmount: CheckedContinuation<Void, Never>?
    var unmountReached = false
    var verifyReached = false
    var reachedVerify: CheckedContinuation<Void, Never>?
    var resumeVerify: CheckedContinuation<Void, Never>?

    init(health: [NTFSHealth] = [.clean, .clean], fail: String? = nil,
         mounted: Bool = true, writable: Bool = false, kind: String = "ntfs",
         changedAt: Int? = nil, pauseUnmount: Bool = false, pauseVerify: Bool = false, mediaChangedAt: Int? = nil) {
        self.healthStates = health; self.fail = fail; self.mounted = mounted
        self.writable = writable; self.kind = kind; self.changedAt = changedAt; self.pauseUnmount = pauseUnmount
        self.pauseVerify = pauseVerify
        self.mediaChangedAt = mediaChangedAt
    }
    func log(_ name: String) throws { calls.append(name); if fail?.split(separator: ",").contains(Substring(name)) == true { throw MountFailure.systemError } }
    func readiness() async throws { try log("ready") }
    func inspect(_ r: MountRequest) async throws -> Volume {
        try log("inspect"); inspectCount += 1
        return Volume(bsdName: r.bsdName, name: "Test", fileSystem: engineStarted ? "macfuse" : kind,
                      mountPath: mounted ? "/Volumes/Test" : nil, capacity: 100, available: 50,
                      isInternal: false, isPhysical: true,
                      access: mounted ? (writable ? .readWrite : .readOnly) : .unmounted,
                      identity: changedAt.map { inspectCount >= $0 } == true ? "media:replaced" : r.identity,
                      mediaRegistryID: mediaChangedAt.map { inspectCount >= $0 } == true ? 999 : r.mediaRegistryID)
    }
    func health(_ r: MountRequest) async throws -> NTFSHealth {
        try log("health"); defer { healthIndex += 1 }
        return healthStates[min(healthIndex, healthStates.count - 1)]
    }
    func claim(_ r: MountRequest) async throws { try log("claim") }
    func release(_ r: MountRequest) async { calls.append("release") }
    func unmount(_ r: MountRequest) async throws {
        try log("unmount")
        if pauseUnmount {
            unmountReached = true; reached?.resume(); reached = nil
            await withCheckedContinuation { resumeUnmount = $0 }
        }
        mounted = false
    }
    func waitForUnmount() async {
        if unmountReached { return }
        await withCheckedContinuation { reached = $0 }
    }
    func continueUnmount() { resumeUnmount?.resume(); resumeUnmount = nil }
    func mount(_ r: MountRequest) async throws { try log("mount"); mounted = true; writable = true; engineStarted = true }
    func verify(_ r: MountRequest) async throws -> Bool {
        try log("verify")
        if pauseVerify {
            verifyReached = true; reachedVerify?.resume(); reachedVerify = nil
            await withCheckedContinuation { resumeVerify = $0 }
        }
        return fail?.contains("verification") != true
    }
    func waitForVerify() async {
        if verifyReached { return }
        await withCheckedContinuation { reachedVerify = $0 }
    }
    func continueVerify() { resumeVerify?.resume(); resumeVerify = nil }
    func stopOwnedEngine(_ r: MountRequest) async throws { try log("stop"); mounted = false; engineStarted = false }
    func restoreReadOnly(_ r: MountRequest) async throws { try log("restore"); mounted = true; writable = false }
}

final class MountCoordinatorTests: XCTestCase {
    func testSameUUIDAndBSDWithDifferentKernelInstanceCannotBeUnmounted() async {
        let backend = TestBackend(mediaChangedAt: 2)
        let request = MountRequest(bsdName: "disk4s1", identity: "same", mediaRegistryID: 100)
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .identityChanged)
        XCTAssertFalse(calls.contains("unmount")); XCTAssertFalse(calls.contains("mount"))
        XCTAssertEqual(calls.last, "release")
    }
    func testPreCancelledOperationNeverReachesBackend() async {
        let backend = TestBackend(), token = OperationCancellation()
        token.cancel()
        let outcome = await MountCoordinator(backend: backend).run(request, cancellation: token)
        let calls = await backend.calls
        XCTAssertEqual(outcome.failure, .cancelled); XCTAssertTrue(calls.isEmpty)
    }
    func testConnectionLossDuringVerifyStopsEngineAndRestoresReadOnly() async {
        let backend = TestBackend(pauseVerify: true), token = OperationCancellation()
        let coordinator = MountCoordinator(backend: backend)
        let task = Task { await coordinator.run(request, cancellation: token) }
        await backend.waitForVerify(); token.cancel(); await backend.continueVerify()
        let result = await task.value
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .cancelled); XCTAssertTrue(result.restoredReadOnly)
        XCTAssertLessThan(calls.firstIndex(of: "stop")!, calls.firstIndex(of: "restore")!)
        XCTAssertEqual(calls.last, "release")
    }
    func testFailedClaimCannotUnmountDisk() async {
        let backend = TestBackend(fail: "claim")
        _ = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertFalse(calls.contains("unmount")); XCTAssertFalse(calls.contains("release"))
    }
    func testRollbackFailureIsReportedAndNotClaimedAsRestored() async {
        let backend = TestBackend(fail: "verification,restore")
        let result = await MountCoordinator(backend: backend).run(request)
        XCTAssertEqual(result.failure, .rollbackFailed); XCTAssertFalse(result.restoredReadOnly)
    }
    func testEngineStopFailurePreventsDefaultRemount() async {
        let backend = TestBackend(fail: "verification,stop")
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .rollbackFailed); XCTAssertFalse(calls.contains("restore"))
        XCTAssertFalse(calls.contains("release"))
    }
    func testCancellationWhileVerifyingCannotReportWritableSuccess() async {
        let backend = TestBackend(pauseVerify: true)
        let coordinator = MountCoordinator(backend: backend)
        let task = Task { await coordinator.run(request) }
        await backend.waitForVerify(); await coordinator.cancel(request.identity)
        await backend.continueVerify()
        let result = await task.value
        XCTAssertEqual(result.failure, .cancelled); XCTAssertTrue(result.restoredReadOnly)
    }
    func testCleanReportWithErrorIsRejected() {
        let bytes = Data(#"{"schemaVersion":1,"engineVersion":"2026.9.28","health":"clean","readOnly":true,"errorNumber":5}"#.utf8)
        XCTAssertThrowsError(try EngineHealthReport.decode(bytes, expectedVersion: "2026.9.28"))
    }
    func testSuccessfulHandoverRechecksHealthAndRetainsClaim() async {
        let backend = TestBackend()
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.stage, .writable)
        XCTAssertEqual(calls.filter { $0 == "health" }.count, 2)
        XCTAssertEqual(calls.filter { ["claim", "unmount", "mount", "verify", "release"].contains($0) }, ["claim", "unmount", "mount", "verify"])
    }
    func testUnsafeHealthNeverUnmounts() async {
        for state in [NTFSHealth.unknown, .dirty, .hibernated, .damaged] {
            let backend = TestBackend(health: [state])
            let result = await MountCoordinator(backend: backend).run(request)
            let calls = await backend.calls
            XCTAssertEqual(result.stage, .blocked)
            XCTAssertFalse(calls.contains("unmount")); XCTAssertFalse(calls.contains("mount"))
        }
    }
    func testHealthChangeAfterUnmountRestoresReadOnly() async {
        let backend = TestBackend(health: [.clean, .hibernated])
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .hibernated); XCTAssertTrue(result.restoredReadOnly)
        XCTAssertFalse(calls.contains("mount")); XCTAssertTrue(calls.contains("restore"))
    }
    func testMountFailureStopsEngineBeforeReadOnlyRollback() async {
        let backend = TestBackend(fail: "mount")
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertTrue(result.restoredReadOnly)
        XCTAssertLessThan(calls.firstIndex(of: "stop")!, calls.firstIndex(of: "restore")!)
    }
    func testVerificationFailureIsNotReportedAsSuccess() async {
        let backend = TestBackend(fail: "verification")
        let result = await MountCoordinator(backend: backend).run(request)
        XCTAssertEqual(result.failure, .verificationFailed); XCTAssertTrue(result.restoredReadOnly)
    }
    func testUnmountFailureNeverStartsEngine() async {
        let backend = TestBackend(fail: "unmount")
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .systemError)
        XCTAssertFalse(calls.contains("mount")); XCTAssertFalse(calls.contains("restore"))
        XCTAssertEqual(calls.last, "release")
    }
    func testBackendFailureDoesNotTouchDisk() async {
        let backend = TestBackend(fail: "ready")
        _ = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(calls, ["ready"])
    }
    func testDifferentDiskAtSameBSDNameIsRejected() async {
        let backend = TestBackend(changedAt: 2)
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .identityChanged); XCTAssertFalse(calls.contains("unmount"))
    }
    func testOtherVendorsReadOnlyMountIsLeftAlone() async {
        let backend = TestBackend(kind: "ufsd_ntfs")
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .foreignDriver); XCTAssertFalse(calls.contains("health"))
    }
    func testExistingWritableMountIsLeftAlone() async {
        let backend = TestBackend(writable: true)
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.stage, .alreadyWritable); XCTAssertFalse(calls.contains("unmount"))
    }
    func testOriginallyUnmountedVolumeIsNotUnexpectedlyRestored() async {
        let backend = TestBackend(fail: "mount", mounted: false)
        let result = await MountCoordinator(backend: backend).run(request)
        let calls = await backend.calls
        XCTAssertFalse(result.restoredReadOnly); XCTAssertFalse(calls.contains("restore"))
    }
    func testCancellationDuringUnmountRestoresReadOnly() async {
        let backend = TestBackend(pauseUnmount: true)
        let coordinator = MountCoordinator(backend: backend)
        let task = Task { await coordinator.run(request) }
        await backend.waitForUnmount()
        await coordinator.cancel(request.identity)
        await backend.continueUnmount()
        let result = await task.value
        XCTAssertEqual(result.failure, .cancelled); XCTAssertTrue(result.restoredReadOnly)
    }
    func testConcurrentRequestCannotStartSecondHandover() async {
        let backend = TestBackend(pauseUnmount: true)
        let coordinator = MountCoordinator(backend: backend)
        let first = Task { await coordinator.run(request) }
        await backend.waitForUnmount()
        let second = await coordinator.run(request)
        XCTAssertEqual(second.failure, .busy)
        await backend.continueUnmount(); _ = await first.value
    }
    func testDisabledCoordinatorMakesNoBackendCalls() async {
        let backend = TestBackend()
        let coordinator = MountCoordinator(backend: backend)
        await coordinator.setEnabled(false)
        let result = await coordinator.run(request)
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .disabled); XCTAssertTrue(calls.isEmpty)
    }
    func testInvalidRequestMakesNoBackendCalls() async {
        let backend = TestBackend()
        let result = await MountCoordinator(backend: backend).run(MountRequest(bsdName: "../../disk4", identity: ""))
        let calls = await backend.calls
        XCTAssertEqual(result.failure, .invalidRequest); XCTAssertTrue(calls.isEmpty)
    }
    func testAutomaticSchedulingCoalescesUpdatesAndResetsOnRemoval() {
        let volume = Volume(bsdName: "disk4s1", name: "Test", fileSystem: "ntfs", mountPath: nil,
                            capacity: 100, available: nil, isInternal: false, isPhysical: true,
                            access: .unmounted, identity: request.identity)
        var schedule = AutomaticMountSchedule()
        XCTAssertEqual(schedule.candidates([volume], enabled: false), [])
        XCTAssertEqual(schedule.candidates([volume], enabled: true), [request])
        XCTAssertEqual(schedule.candidates([volume], enabled: true), [])
        XCTAssertEqual(schedule.candidates([], enabled: true), [])
        XCTAssertEqual(schedule.candidates([volume], enabled: true), [request])
    }
    func testHealthReportCannotAssertWrongEngineOrWritableProbe() throws {
        let report = Data(#"{"schemaVersion":1,"engineVersion":"wrong","health":"clean","readOnly":true,"errorNumber":0}"#.utf8)
        XCTAssertThrowsError(try EngineHealthReport.decode(report, expectedVersion: "2026.9.28"))
        let writable = Data(#"{"schemaVersion":1,"engineVersion":"2026.9.28","health":"clean","readOnly":false,"errorNumber":0}"#.utf8)
        XCTAssertThrowsError(try EngineHealthReport.decode(writable, expectedVersion: "2026.9.28"))
    }
    func testUnvalidatedHardwareCombinationCannotEnableBackend() throws {
        let bytes = Data(#"{"engineVersion":"2026.9.28","fuseVersion":"5.5.0","macOSMajor":27,"physicalWriteValidated":false,"architecture":"arm64"}"#.utf8)
        let validation = try JSONDecoder().decode(EngineValidation.self, from: bytes)
        XCTAssertFalse(validation.supports(osMajor: 27, arch: "arm64", fuse: "5.5.0"))
    }
}
