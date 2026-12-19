import XCTest
@testable import MacNTFSCore

final class DriveApprovalTests: XCTestCase {
    let id = "media:65C3FE18-A950-4E7F-9C02-C8E045E75EAB"
    func key(_ id: String? = nil, uid: uid_t = 501, size: Int64 = 1000, bus: String = "USB",
             backend: MacFUSEBackend = .vfs, arch:String = "x86_64", os: Int = 15) -> String? {
        DriveApproval.key(identity:id ?? self.id,size:size,bus:bus,uid:uid,backend:backend,arch:arch,osMajor:os)
    }
    func volume(_ bsd:String="disk6s1", uuid:String?=nil, physical:Bool=true,
                inside:Bool?=false, mode:AccessMode = .readOnly, kind:String="ntfs") -> Volume {
        Volume(bsdName:bsd,name:"USB",fileSystem:kind,mountPath:mode == .unmounted ? nil : "/Volumes/USB",
               capacity:900,available:500,isInternal:inside,isPhysical:physical,access:mode,
               identity:uuid ?? id,mediaRegistryID:7,approvalKey:key(uuid))
    }
    func queue(_ list:[Volume]) -> AutomaticMountLifecycle {
        var q=AutomaticMountLifecycle()
        q.observe(list)
        q.backend(true,generation:q.powerGeneration)
        return q
    }
    func testScopeBindsIdentityUserAndConfiguration() throws {
        let correct=try XCTUnwrap(key())
        XCTAssertTrue(DriveApproval.validKey(correct))
        for other in [key("volume:"+UUID().uuidString), key(uid:502), key(size:1001), key(bus:"Thunderbolt"),
                      key(backend:.fsKit),key(arch:"arm64"),key(os:26)] {
            XCTAssertNotNil(other)
            XCTAssertNotEqual(other,correct)
        }
    }
    func testOnlyCurrentSelectionMatchesAndCorruptionFailsClosed() throws {
        let one = try XCTUnwrap(key())
        let two = try XCTUnwrap(key("media:" + UUID().uuidString))
        XCTAssertTrue(DriveApproval.matches(Data(one.utf8),key:one))
        XCTAssertFalse(DriveApproval.matches(Data(two.utf8),key:one))
        XCTAssertTrue(DriveApproval.matches(Data(two.utf8),key:two))
        XCTAssertFalse(DriveApproval.matches(Data((one + two).utf8),key:two))
        XCTAssertFalse(DriveApproval.matches(Data(),key:one))
    }

    func testInvalidKeysNeverResolveToPermissions() {
        for bad in ["", "a", "../", String(repeating:"0",count:63)+"\n", String(repeating:"g",count:64)] {
            XCTAssertFalse(DriveApproval.validKey(bad))
            XCTAssertFalse(DriveApproval.granted(bad))
        }
    }
    func testUnknownOrUnstableIdentifiersAreIneligible() {
        for bad in ["","disk4s1","name:USB","media:","media:00000000-0000-0000-0000-000000000000"] {
            XCTAssertNil(key(bad))
        }
        XCTAssertNil(key(size:0))
        XCTAssertNil(key(uid:0))
        XCTAssertNil(key(bus:"Disk Image"))
    }
    func testOnlyReadOnlyPhysicalExternalNativeVolumes() {
        let good=volume()
        XCTAssertTrue(DriveApproval.selectable(good,among:[good]))
        for bad in [volume(physical:false),volume(inside:true),volume(inside:nil),volume(kind:"ufsd_ntfs"),
                    volume(kind:"exfat"),volume(mode:.readWrite),volume(mode:.unmounted),volume(mode:.unknown)] {
            XCTAssertFalse(DriveApproval.selectable(bad,among:[bad]))
            var q=queue([bad])
            XCTAssertNil(q.next(now:0,only:[key()!]))
        }
    }
    func testBothClonesRejected() {
        let duplicates=[volume(),volume("disk3s2")]
        XCTAssertFalse(DriveApproval.selectable(duplicates[0],among:duplicates))
        var q=queue(duplicates)
        XCTAssertNil(q.next(now:0,only:[key()!]))
    }
    func testMissingPermissionNeverConsumesTicket() {
        var q=queue([volume()])
        XCTAssertNil(q.next(now:0,only:[]))
        XCTAssertNil(q.nextDelay(now:0,only:[]))
        XCTAssertEqual(q.next(now:0,only:[key()!])?.request.bsdName,"disk6s1")
    }
    func testScopedQueueSkipsOtherVolumesAndPreservesReattach() throws {
        let other=volume("disk1s1",uuid:"volume:"+UUID().uuidString)
        var q=queue([other,volume()])
        let t=try XCTUnwrap(q.next(now:0,only:[key()!]))
        XCTAssertEqual(t.request.bsdName,"disk6s1")
        XCTAssertTrue(q.complete(t,outcome:MountOutcome(.writable),now:0))
        XCTAssertNil(q.next(now:1,only:[key()!]))
        q.observe([other])
        q.observe([other,volume("disk7s2")])
        XCTAssertEqual(q.next(now:2,only:[key()!])?.request.bsdName,"disk7s2")
    }
    func testRevocationPreventsRetry() throws {
        var q=queue([volume()])
        let t=try XCTUnwrap(q.next(now:0,only:[key()!]))
        XCTAssertTrue(q.complete(t,outcome:MountOutcome(.blocked,failure:.busy),now:0))
        XCTAssertNil(q.nextDelay(now:0,only:[]))
        XCTAssertNil(q.next(now:10,only:[]))
    }
    func testStartupStoreExclusionFailsClosed() {
        XCTAssertTrue(DriveApproval.excludesStartupDisk("disk4s1",stores:["disk0s2","disk3s2"]))
        for stores in [[],[""],["disk4s2"],["disk0s2","disk4s3"],["disk0s2","bogus"]] {
            XCTAssertFalse(DriveApproval.excludesStartupDisk("disk4s1",stores:stores))
        }
    }
}
