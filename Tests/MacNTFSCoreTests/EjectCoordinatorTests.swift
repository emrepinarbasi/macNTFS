import XCTest
@testable import MacNTFSCore

private actor EjectFixture: EjectBackend {
    let snapshots: [EjectSnapshot]
    let unmountFailure: MountFailure?
    let pause: Bool
    var calls: [String] = []
    var index = 0
    var arrived = false
    var arrival: CheckedContinuation<Void, Never>?
    var resume: CheckedContinuation<Void, Never>?
    init(_ snapshots: [EjectSnapshot], fail: MountFailure? = nil, pause: Bool = false) {
        self.snapshots = snapshots; unmountFailure = fail; self.pause = pause
    }
    func snapshot() async throws -> EjectSnapshot {
        calls.append("snapshot"); defer { index += 1 }
        guard index < snapshots.count else { throw MountFailure.identityChanged }
        return snapshots[index]
    }
    func unmountWholeNormally() async throws {
        calls.append("unmount")
        if let unmountFailure { throw unmountFailure }
        if pause {
            arrived = true; arrival?.resume(); arrival = nil
            await withCheckedContinuation { resume = $0 }
        }
    }
    func waitForUnmount() async { if !arrived { await withCheckedContinuation { arrival = $0 } } }
    func continueUnmount() { resume?.resume(); resume = nil }
    func ejectWhole() async throws { calls.append("eject") }
}
final class EjectCoordinatorTests: XCTestCase {
    func testReattachedInstanceWithSameUUIDCannotBeUnmountedFromOldUIRow() async {
        let old = Volume(bsdName: "disk4s1", name: "old", fileSystem: "ntfs", mountPath: nil, capacity: 100,
                         available: nil, isInternal: false, isPhysical: true, access: .unmounted, identity: "volume", mediaRegistryID: 100)
        let current = EjectSnapshot(identity: "volume", wholeRegistryID: 123, externalPhysical: true, mediaRegistryID: 200)
        let fixture = EjectFixture([current])
        do { try await EjectCoordinator.run(old, backend: fixture); XCTFail("Replacement touched") } catch {}
        let calls = await fixture.calls; XCTAssertEqual(calls, ["snapshot"])
    }
    private let initial = EjectSnapshot(identity: "volume", wholeRegistryID: 123, externalPhysical: true)
    private var volume: Volume {
        Volume(bsdName: "disk4s1", name: "scratch", fileSystem: "ntfs", mountPath: "/Volumes/scratch", capacity: 100,
               available: nil, isInternal: false, isPhysical: true, access: .readOnly, identity: "volume")
    }
    func testStableIdentityIsRecheckedBetweenUnmountAndEject() async throws {
        let fixture = EjectFixture([initial, initial])
        try await EjectCoordinator.run(volume, backend: fixture)
        let calls = await fixture.calls; XCTAssertEqual(calls, ["snapshot", "unmount", "snapshot", "eject"])
    }
    func testPartitionReplacementCannotBeEjected() async {
        let replacement = EjectSnapshot(identity: "other", wholeRegistryID: 123, externalPhysical: true)
        let fixture = EjectFixture([initial, replacement])
        do { try await EjectCoordinator.run(volume, backend: fixture); XCTFail("Replacement ejected") } catch {}
        let calls = await fixture.calls; XCTAssertFalse(calls.contains("eject"))
    }
    func testSameUUIDOnAnotherPhysicalInstanceCannotBeEjected() async {
        let replacement = EjectSnapshot(identity: "volume", wholeRegistryID: 456, externalPhysical: true)
        let fixture = EjectFixture([initial, replacement])
        do { try await EjectCoordinator.run(volume, backend: fixture); XCTFail("Physical instance changed") } catch {}
        let calls = await fixture.calls; XCTAssertFalse(calls.contains("eject"))
    }
    func testBusyAndTimedOutUnmountCannotReachEject() async {
        for error in [MountFailure.busy, .systemError] {
            let fixture = EjectFixture([initial], fail: error)
            do { try await EjectCoordinator.run(volume, backend: fixture); XCTFail("Failed unmount ignored") } catch {}
            let calls = await fixture.calls; XCTAssertEqual(calls, ["snapshot", "unmount"])
        }
    }
    func testRemovalAfterUnmountCannotReachEject() async {
        let fixture = EjectFixture([initial])
        do { try await EjectCoordinator.run(volume, backend: fixture); XCTFail("Removed device ejected") } catch {}
        let calls = await fixture.calls; XCTAssertFalse(calls.contains("eject"))
    }
    func testInternalDeviceIsRejectedBeforeUnmount() async {
        let fixture = EjectFixture([EjectSnapshot(identity: "volume", wholeRegistryID: 123, externalPhysical: false)])
        do { try await EjectCoordinator.run(volume, backend: fixture); XCTFail("Internal device accepted") } catch {}
        let calls = await fixture.calls; XCTAssertEqual(calls, ["snapshot"])
    }
    func testCancellationWhileUnmountingPreventsEject() async {
        let fixture = EjectFixture([initial, initial], pause: true), volume = self.volume
        let task = Task { try await EjectCoordinator.run(volume, backend: fixture) }
        await fixture.waitForUnmount(); task.cancel(); await fixture.continueUnmount()
        do { try await task.value; XCTFail("Cancelled eject completed") } catch {}
        let calls = await fixture.calls; XCTAssertEqual(calls, ["snapshot", "unmount"])
    }
}
