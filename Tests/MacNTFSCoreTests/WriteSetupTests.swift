import Foundation
import XCTest
@testable import MacNTFSCore

final class WriteSetupTests: XCTestCase {
    private func state(_ backend: MacFUSEBackend? = .vfs, _ version: String? = "5.5.0",
                       active: Bool = true, signed: Bool = true, installed: Bool = true, registered: Bool = true,
                       pending: Bool = false, result: MountOutcome? = MountOutcome(.waiting)) -> WriteSetup {
        WriteSetup.evaluate(backend: backend, version: version, active: active, signed: signed,
                            protected: installed, registered: registered, pending: pending, reply: result, bootRegistered: true)
    }

    func testStartupJobAppliesOnlyToVFS() {
        func check(_ backend: MacFUSEBackend, _ active: Bool, _ boot: Bool) -> WriteSetup {
            WriteSetup.evaluate(backend:backend,version:"5.5.0",active:active,signed:true,
                                protected:true,registered:true,pending:false,reply:MountOutcome(.waiting),bootRegistered:boot)
        }
        XCTAssertEqual(check(.vfs,true,false),.bootRegistration)
        XCTAssertEqual(check(.vfs,true,true),.ready)
        XCTAssertEqual(check(.vfs,false,true),.vfsApproval)
        XCTAssertEqual(check(.fsKit,true,false),.ready)
        XCTAssertEqual(check(.fsKit,false,true),.fsKitApproval)
        XCTAssertFalse(WriteSetup.bootRegistration.complete)
    }
    func testUnsupportedOSDoesNotSuggestAnInstaller() { XCTAssertEqual(state(nil,nil),.unsupported) }
    func testMissingDriverBeforeService() { XCTAssertEqual(state(.fsKit,nil,registered:false),.driverMissing) }
    func testWrongDriverNeverReportsReady() {
        for version in ["", "5.4.0", "5.5.1", "15.5.0"] { XCTAssertEqual(state(.vfs,version),.driverMismatch) }
    }
    func testVFSRequiresActualDriver() { XCTAssertEqual(state(active:false),.vfsApproval) }
    func testFSKitRequiresUserExtension() { XCTAssertEqual(state(.fsKit,active:false),.fsKitApproval) }
    func testAdHocCannotRegister() { XCTAssertEqual(state(signed:false,registered:false),.signingRequired) }
    func testUnprotectedCopyCannotReuseService() { XCTAssertEqual(state(installed:false),.protectedInstall) }
    func testRegisterOnceThenDirectUserToApproval() {
        XCTAssertEqual(state(registered:false),.authorizeHelper)
        XCTAssertEqual(state(registered:false,pending:true),.approveHelper)
        XCTAssertEqual(state(pending:true),.approveHelper)
    }
    func testMissingOrUnsuccessfulReplyNotReady() {
        XCTAssertEqual(state(result:nil),.checking)
        XCTAssertEqual(state(result:MountOutcome(.failed)),.blocked)
        XCTAssertEqual(state(result:MountOutcome(.waiting,failure:.systemError)),.blocked)
    }
    func testUnvalidatedDriverRemainsBlocked() {
        XCTAssertEqual(state(result:MountOutcome(.blocked,failure:.validationRequired)),.validationRequired)
    }
    func testAuthenticatedReadyReply() {
        XCTAssertEqual(state(),.ready)
        XCTAssertEqual(state(.fsKit),.ready)
    }
    func testPermissionOrderAndResumeAfterRestart() {
        func probe(_ installed:Bool, _ login:Bool, _ pending:Bool, _ driver:Bool,
                   _ registered:Bool = false, _ waiting:Bool = false) -> WriteSetup {
            WriteSetup.evaluate(backend:.fsKit,version:driver ? "5.5.0" : nil,active:driver,signed:true,
                                protected:installed,registered:registered,pending:waiting,
                                reply:MountOutcome(.blocked,failure:.validationRequired),
                                loginEnabled:login,loginPending:pending)
        }
        XCTAssertEqual(probe(false,false,false,false),.protectedInstall)
        XCTAssertEqual(probe(true,false,false,false),.loginRegistration)
        XCTAssertEqual(probe(true,true,true,true,true),.loginApproval)
        XCTAssertEqual(probe(true,true,false,false),.driverMissing)
        XCTAssertEqual(probe(true,true,false,true),.authorizeHelper)
        XCTAssertEqual(probe(true,true,false,true,true,true),.approveHelper)
        XCTAssertEqual(probe(true,true,false,true,true),.validationRequired)
        XCTAssertFalse(probe(true,false,false,true,true).complete)
    }
    func testNoProgressWithMissingComponentOrUnapprovedLogin() {
        for mask in 0..<256 {
            func flag(_ n:Int) -> Bool { mask & (1 << n) != 0 }
            let status = WriteSetup.evaluate(backend:.vfs,version:"5.5.0",active:flag(0),signed:flag(1),
                protected:flag(2),registered:flag(3),pending:flag(4),reply:MountOutcome(.waiting),
                completeBundle:flag(5),loginEnabled:flag(6),loginPending:flag(7),bootRegistered:true)
            XCTAssertEqual(status.complete,mask == 111, "Unexpected state for mask \(mask)")
        }
        XCTAssertEqual(state(result:MountOutcome(.failed,failure:.validationRequired)),.blocked)
    }
    func testInstallerSourceAndVersion() {
        XCTAssertEqual(MacFUSEInstaller.download.scheme,"https")
        XCTAssertEqual(MacFUSEInstaller.download.host,"github.com")
        XCTAssertEqual(MacFUSEInstaller.download.lastPathComponent,"macfuse-\(MacFUSEBackend.requiredVersion).dmg")
        XCTAssertEqual(MacFUSEInstaller.imageDigest.count,64)
        XCTAssertEqual(MacFUSEInstaller.packageDigest.count,64)
    }
    func testTruncatedInstallerNeverMounts() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:url) }
        try Data("invalid".utf8).write(to:url)
        XCTAssertThrowsError(try MacFUSEInstaller.stage(url))
        XCTAssertThrowsError(try MacFUSEInstaller.check(url, size:7, digest:MacFUSEInstaller.imageDigest))
    }
    func testPackageSymlinkRejected() throws {
        let link = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(atPath:link.path,withDestinationPath:"/dev/null")
        defer {try? FileManager.default.removeItem(at:link)}
        XCTAssertThrowsError(try MacFUSEInstaller.check(link,size:0,digest:MacFUSEInstaller.packageDigest))
    }

    private func profile(_ arch:String, _ backend:String, _ major:Int, _ enabled:Bool) -> [String:Any] {
        ["engineVersion":"2026.9.28","architecture":arch,"backend":backend,"macOSMajor":major,
         "fuseVersion":"5.5.0","physicalWriteValidated":enabled]
    }
    private func decode(_ object:Any) throws -> EngineValidations {
        try JSONDecoder().decode(EngineValidations.self,from:JSONSerialization.data(withJSONObject:object))
    }
    func testValidationMatrixIsPerPlatform() throws {
        let table = try decode(["schemaVersion":1,"records":[profile("x86_64","vfs",15,true),profile("arm64","fskit",26,false)]])
        XCTAssertTrue(table.supports(osMajor:15,arch:"x86_64",fuse:"5.5.0",selected:.vfs))
        XCTAssertFalse(table.supports(osMajor:26,arch:"arm64",fuse:"5.5.0",selected:.fsKit))
        XCTAssertFalse(table.supports(osMajor:15,arch:"x86_64",fuse:"5.5.0",selected:.fsKit))
    }
    func testAmbiguousOrUnsupportedValidationIsDenied() throws {
        let row=profile("arm64","fskit",26,true)
        let table=try decode(["schemaVersion":1,"records":[row,row]])
        XCTAssertFalse(table.supports(osMajor:26,arch:"arm64",fuse:"5.5.0",selected:.fsKit))
        XCTAssertThrowsError(try decode(["schemaVersion":2,"records":[row]]))
        XCTAssertFalse(try decode(profile("arm64","fskit",26,false)).supports(osMajor:26,arch:"arm64",fuse:"5.5.0",selected:.fsKit))
    }
}
