import XCTest
@testable import MacNTFSCore

final class WritePolicyTests: XCTestCase {
    private func volume(kind: String = "ntfs", device: String = "disk4s1", internalDevice: Bool? = false,
                        physical: Bool = true, mounted: Bool = false, access: AccessMode? = nil) -> Volume {
        Volume(bsdName: device, name: "Test", fileSystem: kind,
               mountPath: mounted ? "/Volumes/Test" : nil, capacity: 1000, available: 500,
               isInternal: internalDevice, isPhysical: physical,
               access: access ?? (mounted ? .readOnly : .unmounted))
    }

    private func preflight(health: NTFSHealth = .clean, driver: Bool = true,
                           helper: Bool = true, enabled: Bool = true) -> WritePreflight {
        WritePreflight(automaticEnabled: enabled, verifiedDriver: driver, authenticatedHelper: helper, health: health)
    }

    func testUnknownHealthFailsClosed() {
        XCTAssertEqual(WritePolicy.blocks(for: volume(), preflight: preflight(health: .unknown)), [.healthUnknown])
    }

    func testAllUnsafeHealthStatesBlockWriting() {
        for health in [NTFSHealth.dirty, .hibernated, .damaged] {
            XCTAssertTrue(WritePolicy.blocks(for: volume(), preflight: preflight(health: health)).contains(.unsafeVolume))
        }
    }

    func testPrototypeAlwaysReportsUnavailableBackendAndHelper() {
        let blocks = WritePolicy.blocks(for: volume(), preflight: preflight(health: .unknown, driver: false, helper: false))
        XCTAssertEqual(Set(blocks), [.driverUnavailable, .helperUnavailable, .healthUnknown])
    }

    func testExistingMountBlocksSecondDriverEvenWhenReadOnly() {
        XCTAssertTrue(WritePolicy.blocks(for: volume(mounted: true), preflight: preflight()).contains(.mountedByAnotherDriver))
    }

    func testInconsistentMountMetadataBlocksWriting() {
        XCTAssertTrue(WritePolicy.blocks(for: volume(access: .readWrite), preflight: preflight()).contains(.mountedByAnotherDriver))
    }

    func testInternalAndUnknownLocationAreRejected() {
        for location in [true, nil] as [Bool?] {
            let disk = volume(internalDevice: location)
            XCTAssertTrue(WritePolicy.blocks(for: disk, preflight: preflight()).contains(.internalOrUnknownDevice))
            XCTAssertFalse(disk.canEject)
        }
    }

    func testVirtualDisksAreRejected() {
        XCTAssertTrue(WritePolicy.blocks(for: volume(physical: false), preflight: preflight()).contains(.virtualDevice))
        XCTAssertFalse(volume(physical: false).canEject)
    }

    func testGPTContentAndExFATAreNotNTFS() {
        for kind in ["Microsoft Basic Data", "Windows_NTFS", "exfat", "apfs", "unknown", "not-ntfs"] {
            XCTAssertFalse(Volume.isNTFS(kind), kind)
            XCTAssertTrue(WritePolicy.blocks(for: volume(kind: kind), preflight: preflight()).contains(.notNTFS))
        }
    }

    func testKnownDriverKindsRecognizedCaseInsensitively() {
        for kind in ["ntfs", "NTFS", "ntfs-3g", "ufsd_NTFS", "tuxera_ntfs", "fusefs_ntfs"] {
            XCTAssertTrue(Volume.isNTFS(kind), kind)
        }
    }

    func testOnlyBSDPartitionsAccepted() {
        for name in ["disk4", "/dev/disk4s1", "disk4s1;reboot", "../disk4s1", "rdisk4s1", "disk4s1\n"] {
            XCTAssertFalse(Volume.isValidPartition(name), name)
            XCTAssertFalse(volume(device: name).canEject)
        }
        XCTAssertTrue(Volume.isValidPartition("disk12s34"))
    }

    func testDisabledPreferenceBlocksOtherwiseCleanVolume() {
        XCTAssertEqual(WritePolicy.blocks(for: volume(), preflight: preflight(enabled: false)), [.disabled])
    }

    func testCleanExclusiveVolumePassesPreflightOnly() {
        XCTAssertTrue(WritePolicy.blocks(for: volume(), preflight: preflight()).isEmpty)
    }
}
