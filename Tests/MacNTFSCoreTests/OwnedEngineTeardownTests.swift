import XCTest
@testable import MacNTFSCore

private actor TeardownFixture: OwnedEngineTeardownBackend {
    let states: [OwnedMountState]
    let busy: Bool
    let peer: Bool
    let disconnected: Bool
    var calls: [String] = []
    var index = 0
    init(_ states: [OwnedMountState], busy: Bool = false, peer: Bool = true, disconnected: Bool = false) {
        self.states = states; self.busy = busy; self.peer = peer; self.disconnected = disconnected
    }
    func state() async throws -> OwnedMountState {
        calls.append("state"); defer { index += 1 }
        return states[min(index, states.count - 1)]
    }
    func unmountNormally() async throws { calls.append("unmount"); if busy { throw MountFailure.busy } }
    func stopUnmountedEngine() async throws -> Bool {
        calls.append("stop")
        if disconnected { throw MountFailure.backendUnavailable }
        return peer
    }
}
final class OwnedEngineTeardownTests: XCTestCase {
    func testOwnedMountStopsOnlyAfterNormalUnmountAndFinalAbsenceCheck() async throws {
        let fixture = TeardownFixture([.owned, .absent, .absent])
        try await OwnedEngineTeardown.stop(fixture)
        let calls = await fixture.calls
        XCTAssertEqual(calls, ["state", "unmount", "state", "stop", "state"])
    }
    func testBusyUnmountCannotReachEngineStop() async {
        let fixture = TeardownFixture([.owned], busy: true)
        do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Busy mount stopped") } catch {}
        let calls = await fixture.calls
        XCTAssertEqual(calls, ["state", "unmount"])
    }
    func testForeignAndUnknownMountsAreUntouched() async {
        for state in [OwnedMountState.foreign, .unknown] {
            let fixture = TeardownFixture([state])
            do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Unverified mount touched") } catch {}
            let calls = await fixture.calls; XCTAssertEqual(calls, ["state"])
        }
    }
    func testMountPersistsAfterUnmountCannotReachStop() async {
        let fixture = TeardownFixture([.owned, .owned])
        do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Mounted engine stopped") } catch {}
        let calls = await fixture.calls; XCTAssertFalse(calls.contains("stop"))
    }
    func testMissingPeerCannotBeCountedAsSafeStop() async {
        let fixture = TeardownFixture([.absent], disconnected: true)
        do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Missing peer accepted") } catch {}
        let calls = await fixture.calls; XCTAssertEqual(calls, ["state", "state", "stop"])
    }
    func testPeerRefusalPreventsSuccessfulTeardown() async {
        let fixture = TeardownFixture([.absent], peer: false)
        do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Refused stop accepted") } catch {}
    }
    func testLateRemountPreventsSuccessfulTeardown() async {
        let fixture = TeardownFixture([.absent, .absent, .owned])
        do { try await OwnedEngineTeardown.stop(fixture); XCTFail("Late mount ignored") } catch {}
    }
    func testAlreadyUnmountedEngineNeedsNoAdditionalUnmount() async throws {
        let fixture = TeardownFixture([.absent])
        try await OwnedEngineTeardown.stop(fixture)
        let calls = await fixture.calls; XCTAssertFalse(calls.contains("unmount"))
    }
}
