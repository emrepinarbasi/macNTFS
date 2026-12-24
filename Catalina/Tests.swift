import Foundation
import Darwin
import DiskArbitration

@main enum Checks {
    static var count = 0
    static func expect(_ value: Bool, _ message: String) {
        guard value else { print("FAIL",message); exit(1) }
        count += 1
        print("PASS",message)
    }
    static func main() throws {
        for major in 10...15 {
            expect(MacFUSEBackend.select(major:major,minor:major == 10 ? 15 : 0,nativeIntel:true) == .vfs,"Intel \(major)")
        }
        expect(MacFUSEBackend.select(major:10,minor:14,nativeIntel:true) == nil,"Mojave excluded")
        expect(MacFUSEBackend.select(major:15,minor:5,nativeIntel:false) == nil,"Rosetta excluded")
        expect(MacFUSEBackend.select(major:26,minor:0,nativeIntel:true) == nil,"outside kext range")
        expect(Driver.allowed("4.10.2",major:10),"legacy driver")
        expect(!Driver.allowed("5.5.0",major:10),"unsupported driver")
        expect(Driver.allowed("5.5.0",major:15),"existing 5.5.0")
        expect(!Driver.allowed("4.10.1",major:10),"unknown version fails closed")
        let config: [Setup.Step] = [.unsupported,.install,.login,.driver,.verify,.boot,.daemon,.finish,.ready]
        for i in config.indices {
            expect(Setup.next(supported:i>0,installed:i>1,consent:i>2,driver:i>3,loaded:i>4,helper:i>6,completed:i>7,boot:i>5) == config[i],"setup gate \(i)")
        }
        expect(Setup.loginConfig["ProgramArguments"] as? [String] == ["/usr/bin/open","-g",WriteSetup.installedPath],"protected launch path")
        expect(Setup.loginConfig["RunAtLoad"] as? Bool == true,"automatic launch")
        let id = "media:" + UUID().uuidString
        func key(_ uid: uid_t = 502, _ size: Int64 = 1000, _ bus: String = "USB", _ identity: String? = nil) -> String? {
            DriveApproval.key(identity:identity ?? id,size:size,bus:bus,uid:uid,backend:.vfs,arch:"x86_64",osMajor:10)
        }
        guard let hash = key() else { fatalError("approval") }
        expect(DriveApproval.validKey(hash),"selection key")
        expect(hash != key(503),"user isolation")
        expect(hash != key(502,2000),"size change")
        expect(key(0) == nil,"root excluded")
        expect(key(502,1000,"Disk Image") == nil,"virtual device excluded")
        expect(key(502,1000,"USB","media:bad") == nil,"unstable identifier")
        let d = Volume(bsdName:"disk7s1",name:"Test",fileSystem:"ntfs",mountPath:"/Volumes/Test",capacity:1000,available:500,isInternal:false,isPhysical:true,access:.readOnly,identity:id,mediaRegistryID:725,approvalKey:hash)
        expect(DriveApproval.selectable(d,among:[d]),"external NTFS")
        expect(!DriveApproval.selectable(d,among:[d,d]),"conflicting identity")
        var info: [String:Any] = ["DeviceIdentifier":"disk7s1","DeviceNode":"/dev/disk7s1","ParentWholeDisk":"disk7",
            "WholeDisk":false,"FilesystemType":"ntfs","Internal":false,"WritableMedia":true,"BusProtocol":"USB"]
        func safe(_ startup: [String] = ["disk1s2"]) -> Bool { Target.eligible(info,bsd:"disk7s1",stores:startup) }
        expect(safe(),"known physical partition")
        expect(!safe([]),"unknown startup")
        expect(!safe(["disk7s3"]),"same physical startup disk")
        info["Internal"] = true
        expect(!safe(),"internal drive")
        info["Internal"] = false
        info["FilesystemType"] = "exfat"
        expect(!safe(),"exFAT")
        info["FilesystemType"] = "ntfs"
        info["WritableMedia"] = false
        expect(!safe(),"locked media")
        let options = MacFUSEBackend.vfs.options(uid:502,gid:20).split(separator:",")
        expect(["norecover","noexec","nosuid","nodev","no_def_opts","no_detach","default_permissions","umask=077"].allSatisfy(options.contains),"restricted VFS flags")
        for health: NTFSHealth in [.clean,.dirty,.damaged,.hibernated,.unknown] {
            let pf = WritePreflight(automaticEnabled:true,verifiedDriver:true,authenticatedHelper:true,health:health)
            expect(WritePolicy.blocks(for:d,preflight:pf).contains(health == .unknown ? .healthUnknown : .unsafeVolume) == (health != .clean),"health \(health.rawValue)")
        }
        expect((try MountTable.read()).count > 0,"mount snapshot")
        let mount = MountedFileSystem(point:"/Volumes/MacNTFS-" + UUID().uuidString,source:"/dev/disk7s1",kind:"macfuse",readOnly:false,capacity:nil,available:nil)
        expect(legacyMount(mount,bsd:"disk7s1"),"identify supervised macFUSE")
        expect(!legacyMount(mount,bsd:"disk7s2"),"reject other partition")
        let other = MountedFileSystem(point:"/Volumes/Other",source:"/dev/disk7s1",kind:"macfuse",readOnly:false,capacity:nil,available:nil)
        expect(!legacyMount(other,bsd:"disk7s1"),"reject unrelated macFUSE")
        let image = URL(fileURLWithPath:CommandLine.arguments[1])
        expect((try? MacFUSEInstaller.check(image,size:6_476_618,digest:"invalid")) == nil,"tampered installer")
        let pkg = try MacFUSEInstaller.stage(image)
        defer { try? FileManager.default.removeItem(at:pkg); _ = rmdir(pkg.deletingLastPathComponent().path) }
        expect(pkg.lastPathComponent == "Install macFUSE.pkg","signed image and package verification")
        print("PASS \(count) Catalina checks")
    }
}
