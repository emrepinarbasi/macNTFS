import XCTest
@testable import MacNTFSCore

final class DashboardTests: XCTestCase {
    func drive(_ fs: String, internalDevice: Bool? = true, physical: Bool = true, mounted: Bool = true) -> Volume {
        Volume(bsdName: "disk7s1", name: "Archive", fileSystem: fs,
               mountPath: mounted ? "/Volumes/Archive" : nil, capacity: 1000, available: 800,
               isInternal: internalDevice, isPhysical: physical, access: mounted ? .readWrite : .unmounted, mediaRegistryID: 17)
    }
    func testMountedInternalNTFSIsVisibleWithoutEjectOrGrant() {
        let d = drive("ntfs")
        XCTAssertTrue(d.visibleInDashboard)
        XCTAssertFalse(d.canEject)
        XCTAssertFalse(DriveApproval.selectable(d, among: [d]))
    }
    func testInternalVolumesExcludedWhenUnrelated() {
        XCTAssertFalse(drive("apfs").visibleInDashboard)
        XCTAssertTrue(drive("ntfs", mounted:false).visibleInDashboard)
        XCTAssertFalse(drive("ntfs", physical:false).visibleInDashboard)
        XCTAssertFalse(drive("ntfs", internalDevice:nil).visibleInDashboard)
    }
    func testExternalNTFSRemainsVisible() {
        XCTAssertTrue(drive("ntfs-3g", internalDevice:false).visibleInDashboard)
        XCTAssertTrue(drive("ntfs", internalDevice:false,mounted:false).visibleInDashboard)
        XCTAssertFalse(drive("exfat",internalDevice:false).visibleInDashboard)
    }
    func testPartitionActionsMatchActualState() {
        for inside in [true,false] {
            XCTAssertEqual(drive("ntfs",internalDevice:inside).partitionAction,.disconnect)
            let off = drive("ntfs",internalDevice:inside,mounted:false)
            XCTAssertEqual(off.partitionAction,.connect)
            XCTAssertTrue(off.visibleInDashboard)
            XCTAssertFalse(DriveApproval.selectable(off,among:[off]))
        }
        XCTAssertNil(drive("apfs").partitionAction)
        XCTAssertNil(drive("exfat").partitionAction)
        XCTAssertNil(drive("ntfs",physical:false).partitionAction)
        XCTAssertNil(drive("ntfs",internalDevice:nil).partitionAction)
    }
    func testPartitionControlRejectsStaleOrAmbiguousRecords() {
        func item(_ bsd:String, _ registry:UInt64?, _ mode:AccessMode, _ path:String?) -> PartitionAction? {
            Volume(bsdName:bsd,name:"Archive",fileSystem:"ntfs",mountPath:path,capacity:10,
                   available:nil,isInternal:true,isPhysical:true,access:mode,mediaRegistryID:registry).partitionAction
        }
        XCTAssertNil(item("disk7",9,.unmounted,nil))
        XCTAssertNil(item("disk7s1",nil,.unmounted,nil))
        XCTAssertNil(item("disk7s1",0,.readOnly,"/Volumes/Archive"))
        XCTAssertNil(item("disk7s1",9,.readOnly,nil))
        XCTAssertNil(item("disk7s1",9,.unknown,"/Volumes/Archive"))
        XCTAssertNil(item("disk7s1",9,.unmounted,"/Volumes/Archive"))
        XCTAssertEqual(item("disk7s1",9,.readOnly,"/Volumes/Archive"),.disconnect)
    }
    func testManualReconnectOnlyResumesOneAttachment() {
        func external(_ partition:String, _ registry:UInt64) -> Volume {
            Volume(bsdName:partition,name:"Test",fileSystem:"ntfs",mountPath:"/Volumes/Test",capacity:10,
                   available:nil,isInternal:false,isPhysical:true,access:.readOnly,identity:partition,
                   mediaRegistryID:registry,approvalKey:partition)
        }
        let a=external("disk7s1",42), b=external("disk7s2",43)
        var queue = AutomaticMountLifecycle()
        queue.observe([a,b])
        queue.backend(true,generation:queue.powerGeneration)
        queue.manualDisconnect(a,disconnected:true)
        XCTAssertNil(queue.next(now:0,only:[a.id]))
        XCTAssertEqual(queue.nextDelay(now:0,only:[b.id]),0)
        queue.manualDisconnect(b,disconnected:true)
        queue.manualDisconnect(external("disk7s1",56),disconnected:false)
        XCTAssertNil(queue.next(now:0))
        queue.manualDisconnect(a,disconnected:false)
        XCTAssertNil(queue.next(now:0,only:[b.id]))
        XCTAssertEqual(queue.next(now:0,only:[a.id])?.request.bsdName,a.id)
    }
    func testLaunchdBundleProgramRequiresKernelPath() {
        let rel = "Contents/Library/HelperTools/org.macntfs.MountHelper"
        XCTAssertNil(WriteSetup.containingApp(executable: rel))
        XCTAssertNil(WriteSetup.containingApp(executable: "/"+rel))
        XCTAssertEqual(WriteSetup.containingApp(executable: WriteSetup.installedPath+"/"+rel), WriteSetup.installedPath)
        XCTAssertNil(WriteSetup.containingApp(executable: WriteSetup.installedPath+"/"+rel+".other"))
        XCTAssertNil(WriteSetup.helperBundlePath())
    }
}
