import XCTest
@testable import MacNTFSCore

final class OwnedMountSnapshotTests: XCTestCase {
    func testOldEngineNeverMapsOntoReattachedInstanceWithSameUUIDAndBSD() {
        let replacement = Volume(bsdName: "disk6s1", name: "new", fileSystem: "ntfs", mountPath: nil,
            capacity: 100, available: nil, isInternal: false, isPhysical: true, access: .unmounted,
            identity: "same", mediaRegistryID: 200)
        let old = OwnedMountSnapshot(request: MountRequest(bsdName: "disk6s1", identity: "same", mediaRegistryID: 100),
            path: "/Volumes/MacNTFS/old", sourceBSD: "disk9s1", readOnly: false)
        XCTAssertEqual(OwnedMountSnapshot.merge([replacement], owned: [old]), [replacement])
    }
    private func volume(_ bsd: String, identity: String, kind: String = "ntfs") -> Volume {
        Volume(bsdName: bsd, name: bsd, fileSystem: kind, mountPath: nil, capacity: 100,
               available: nil, isInternal: false, isPhysical: true, access: .unmounted, identity: identity)
    }
    func testSyntheticMountIsPresentedOnItsOriginalPhysicalDiskOnly() {
        let physical = volume("disk6s1", identity: "original")
        let synthetic = volume("disk9s1", identity: "virtual", kind: "macfuse")
        let unrelated = volume("disk10s1", identity: "other", kind: "macfuse")
        let lease = OwnedMountSnapshot(request: MountRequest(bsdName: "disk6s1", identity: "original"),
                                       path: "/Volumes/MacNTFS/owned", sourceBSD: "disk9s1", readOnly: false)
        let result = OwnedMountSnapshot.merge([physical, synthetic, unrelated], owned: [lease])
        XCTAssertEqual(result.map(\.bsdName), ["disk6s1", "disk10s1"])
        XCTAssertEqual(result[0].mountPath, lease.path); XCTAssertEqual(result[0].access, .readWrite)
        XCTAssertTrue(result[0].isNTFS); XCTAssertTrue(result[0].canEject)
        XCTAssertEqual(result[1], unrelated)
    }
    func testReusedBSDNameNeverGetsAnOldMountPath() {
        let replaced = volume("disk6s1", identity: "replacement")
        let lease = OwnedMountSnapshot(request: MountRequest(bsdName: "disk6s1", identity: "old"),
                                       path: "/Volumes/MacNTFS/old", sourceBSD: "disk9s1", readOnly: false)
        XCTAssertEqual(OwnedMountSnapshot.merge([replaced], owned: [lease]), [replaced])
    }
    func testReadOnlyFallbackIsPresentedAsReadOnly() {
        let physical = volume("disk6s1", identity: "original")
        let lease = OwnedMountSnapshot(request: MountRequest(bsdName: "disk6s1", identity: "original"),
                                       path: "/Volumes/MacNTFS/owned", sourceBSD: "disk9s1", readOnly: true)
        XCTAssertEqual(OwnedMountSnapshot.merge([physical], owned: [lease])[0].access, .readOnly)
    }
}
