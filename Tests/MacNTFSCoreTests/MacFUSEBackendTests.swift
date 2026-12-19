import XCTest
@testable import MacNTFSCore

final class MacFUSEBackendTests: XCTestCase {
    private let point = "/Volumes/MacNTFS/test"
    private let partition = "disk6s1"
    private let physical = "/dev/disk6s1"
    private let synthetic = "/dev/disk9s1"

    func testSelectionIsLimitedToNativeIntelOnSequoia() {
        XCTAssertNil(MacFUSEBackend.select(major: 14, minor: 7, nativeIntel: true))
        XCTAssertNil(MacFUSEBackend.select(major: 15, minor: 3, nativeIntel: true))
        for minor in [4, 7] {
            XCTAssertEqual(MacFUSEBackend.select(major: 15, minor: minor, nativeIntel: true), .vfs)
            XCTAssertEqual(MacFUSEBackend.select(major: 15, minor: minor, nativeIntel: false), .fsKit)
        }
        XCTAssertEqual(MacFUSEBackend.select(major: 26, minor: 0, nativeIntel: true), .fsKit)
        XCTAssertEqual(MacFUSEBackend.select(major: 27, minor: 0, nativeIntel: false), .fsKit)
    }

    func testVFSUsesFinderAttributesAndOnlyDesktopOwner() {
        let options = MacFUSEBackend.vfs.options(uid: 502, gid: 21)
        XCTAssertEqual(options, "no_def_opts,silent,auto_xattr,no_detach,local,norecover,nosuid,nodev,noexec,default_permissions,uid=502,gid=21,umask=077")
    }

    func testFSKitKeepsExplicitBackend() {
        XCTAssertEqual(MacFUSEBackend.fsKit.options(uid: 502, gid: 21),
                       "no_detach,backend=fskit,local,norecover,nosuid,nodev,default_permissions,uid=502,gid=21,umask=077")
    }

    func testPhysicalAndSyntheticSourcesCannotBeInterchanged() {
        for invalid in ["", "/dev/disk6", "/dev/rdisk6s1", "/dev/disk6s1/../disk9s1", "disk6s1"] {
            for backend in [MacFUSEBackend.vfs, .fsKit] {
                XCTAssertFalse(backend.accepts(source: invalid, partition: partition))
            }
        }
        XCTAssertFalse(MacFUSEBackend.vfs.accepts(source: synthetic, partition: partition))
        XCTAssertFalse(MacFUSEBackend.fsKit.accepts(source: physical, partition: partition))
    }

    func testVFSRequiresExactWritableExternalPartition() {
        let info: [String: Any] = ["DeviceNode": physical, "BusProtocol": "USB", "Internal": false,
                                    "WritableVolume": true, "MountPoint": point]
        func accepts(_ value: [String: Any]) -> Bool {
            MacFUSEBackend.vfs.verifies(value, source: physical, partition: partition, point: point)
        }
        XCTAssertTrue(accepts(info))
        for key in info.keys {
            var missing = info
            missing.removeValue(forKey: key)
            XCTAssertFalse(accepts(missing))
        }
        let bad: [String: Any] = ["DeviceNode": synthetic, "BusProtocol": "Disk Image", "Internal": true,
                                   "WritableVolume": false, "MountPoint": "/Volumes/elsewhere"]
        for (key, value) in bad {
            var altered = info
            altered[key] = value
            XCTAssertFalse(accepts(altered))
        }
    }

    func testFSKitStillRequiresDiskImageMetadata() {
        var disk: [String: Any] = ["DeviceNode": synthetic, "BusProtocol": "Disk Image",
                                   "WritableVolume": true, "MountPoint": point]
        XCTAssertTrue(MacFUSEBackend.fsKit.verifies(disk, source: synthetic, partition: partition, point: point))
        disk["BusProtocol"] = "USB"
        XCTAssertFalse(MacFUSEBackend.fsKit.verifies(disk, source: synthetic, partition: partition, point: point))
    }

    func testOldValidationCannotAuthorizeVFS() throws {
        var fields: [String: Any] = ["engineVersion": "2026.9.28", "fuseVersion": "5.5.0",
                                     "macOSMajor": 15, "physicalWriteValidated": true, "architecture": "x86_64"]
        func supports(_ backend: MacFUSEBackend) throws -> Bool {
            let data = try JSONSerialization.data(withJSONObject: fields)
            return try JSONDecoder().decode(EngineValidation.self, from: data)
                .supports(osMajor: 15, arch: "x86_64", fuse: "5.5.0", selected: backend)
        }
        XCTAssertFalse(try supports(.vfs))
        XCTAssertTrue(try supports(.fsKit))
        fields["backend"] = "vfs"
        XCTAssertTrue(try supports(.vfs))
        XCTAssertFalse(try supports(.fsKit))
        fields["physicalWriteValidated"] = false
        XCTAssertFalse(try supports(.vfs))
    }

    func testVFSLeasePreservesPhysicalRow() {
        let volume = Volume(bsdName: partition, name: "USB", fileSystem: "ntfs", mountPath: nil,
                            capacity: 100, available: nil, isInternal: false, isPhysical: true,
                            access: .unmounted, identity: "id", mediaRegistryID: 101)
        let request = MountRequest(bsdName: partition, identity: "id", mediaRegistryID: 101)
        let lease = OwnedMountSnapshot(request: request, path: point, sourceBSD: partition, readOnly: false)
        let mapped = OwnedMountSnapshot.merge([volume], owned: [lease])
        XCTAssertEqual(mapped.map(\.bsdName), [partition])
        XCTAssertEqual(mapped.first?.mountPath, point)
        XCTAssertEqual(mapped.first?.access, .readWrite)
    }
}
