import Foundation
import DiskArbitration
import Darwin

private let stopRequest = DispatchSemaphore(value:0)
private var stopping = false
private func cancelled() -> Bool {
    if !stopping && stopRequest.wait(timeout:.now()) == .success { stopping = true }
    return stopping
}
private func deny() -> Unmanaged<DADissenter> {
    Unmanaged.passRetained(DADissenterCreate(nil,DAReturn(kDAReturnBusy),"MacNTFS Catalina active" as CFString))
}
private final class Claim {
    let session: DASession
    let disk: DADisk
    let queue = DispatchQueue(label:"org.macntfs.Catalina.claim")
    let done = DispatchSemaphore(value:0)
    var acquired = false
    init(_ t: Target) throws {
        guard let s = DASessionCreate(nil), let d = DADiskCreateFromBSDName(nil,s,t.bsd) else {throw Refusal("Disk Arbitration")}
        session = s
        disk = d
        let context = Unmanaged.passUnretained(self).toOpaque()
        DASessionSetDispatchQueue(s,queue)
        DARegisterDiskMountApprovalCallback(s,nil,{ disk,ctx in
            guard let ctx else {return nil}
            return CFEqual(disk,Unmanaged<Claim>.fromOpaque(ctx).takeUnretainedValue().disk) ? deny() : nil
        },context)
        DADiskClaim(d,0,{_,_ in deny()},nil,{ _,failure,ctx in
            guard let ctx else {return}
            let me = Unmanaged<Claim>.fromOpaque(ctx).takeUnretainedValue()
            me.acquired = failure == nil
            me.done.signal()
        },context)
    }
    func wait() throws {
        try require(done.wait(timeout:.now()+15) == .success && acquired && DADiskIsClaimed(disk),"exclusive claim failed")
    }
    func release() {
        if acquired { DADiskUnclaim(disk) }
        DASessionSetDispatchQueue(session,nil)
        queue.sync {}
    }
}

private final class Mount {
    let t: Target
    var point: String { t.point }
    var owner: uid_t { t.account.uid }
    var group: gid_t { t.account.gid }
    var lock: Claim?
    var child: Child?
    var created: ino_t?
    var cleanDetach = false
    init(_ target: Target) { t = target }
    func mount() throws {
        try t.geometry(native:true)
        try require(!cancelled(),"shutdown")
        try require(t.approved,"selection revoked")
        _ = try command("/usr/sbin/diskutil",["unmount",t.path])
        note("native NTFS unmounted normally")
        do {
            try t.geometry(native:false)
            let claim = try Claim(t)
            lock = claim
            try claim.wait()
            try t.geometry(native:false)
            try checkHealth(t)
            try t.geometry(native:false)
            try Driver.check(load:false)
            try t.geometry(native:false)
            try require(t.approved,"selection revoked")
            try require(!cancelled() && DADiskIsClaimed(claim.disk),"claim lost or shutting down")
            // Never adopt or overwrite a pre-existing /Volumes path.
            try require(mkdir(point,0o700)==0,"mount directory unavailable")
            var s = stat()
            try require(lstat(point,&s)==0 && (s.st_mode & S_IFMT)==S_IFDIR && s.st_uid==0,"mount directory")
            created = s.st_ino
            try require(chmod(point,0o700)==0 && chown(point,owner,group)==0,"mount owner")
            try require(!cancelled() && DADiskIsClaimed(claim.disk),"mount cancelled")
            let p = try Child(t,writable:true)
            child = p
            for _ in 0..<125 {
                try require(!cancelled() && p.alive(),"engine stopped before mount \(p.status ?? -1)")
                if let m = try MountTable.mounted(at:point) {
                    try require(m.kind=="macfuse" && m.source==t.path && !m.readOnly,"unexpected driver or mode")
                    try t.identity()
                    try require(DADiskIsClaimed(claim.disk),"lost claim")
                    let table = try MountTable.read()
                    try require(table.filter({$0.source == t.path}).count == 1,"multiple mounts")
                    note("READY macFUSE \(t.bsd)")
                    return
                }
                usleep(200000)
            }
            throw Refusal("mount timeout")
        } catch {
            note("mount refused: \(error)")
            closeMount(restore:true)
            throw error
        }
    }
    func supervise() {
        while !cancelled() {
            if !t.approved { break }
            do {
                guard let current = try MountTable.mounted(at:point) else { break }
                if current.source != t.path || current.kind != "macfuse" || current.readOnly || child?.alive() != true { break }
            } catch { note("mount table unavailable, retaining claim") }
            sleep(2)
        }
        closeMount(restore:false)
    }
    func closeMount(restore: Bool) {
        // No forced unmount. Keep the claim until both kernel and process agree.
        if let p = child {
            while true {
                do {
                    if let m = try MountTable.mounted(at:point) {
                        guard m.source == t.path && m.kind == "macfuse" else {
                            if !p.alive() { break }
                            throw Refusal("foreign mount, leaving untouched")
                        }
                        _ = try command("/sbin/umount",[point])
                        note("normal unmount")
                        continue
                    }
                    if p.wait(5) { break }
                    if try MountTable.mounted(at:point) == nil {
                        p.terminateAfterProofOfAbsence()
                        if p.wait(5) { break }
                    }
                } catch { note("waiting for safe unmount: \(error)") }
                sleep(3)
            }
            note("engine exit \(p.status ?? -1)")
        }
        if let inode = created {
            var s = stat()
            if lstat(point,&s)==0 && s.st_ino == inode && s.st_mode & S_IFMT == S_IFDIR { _ = rmdir(point) }
        }
        if child != nil && lock?.acquired == true {
            do {
                try t.geometry(native:false)
                try checkHealth(t)
                cleanDetach = child?.status == 0
            } catch { note("post-check failed: \(error)") }
        }
        lock?.release()
        if restore {
            do {
                try t.geometry(native:false)
                if try MountTable.read().allSatisfy({$0.source != t.path && $0.point != point}) {
                    _ = try command("/usr/sbin/diskutil",["mount","readOnly",t.path])
                    note("restored native read-only")
                }
            } catch { note("could not restore read-only: \(error)") }
        }
    }
}
@main struct Service {
    static func main() {
        guard getuid()==0, geteuid()==0 else {exit(77)}
        let a = CommandLine.arguments
        if a.count == 5 && a[0] == service { worker(a[1],a[2],a[3],a[4]) }
        guard a.count == 1, a[0] == service else {exit(64)}
        umask(0o077)
        let handlers = [SIGTERM,SIGINT].map { sig -> DispatchSourceSignal in
            signal(sig,SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal:sig,queue:.global())
            src.setEventHandler { stopRequest.signal() }
            src.resume()
            return src
        }
        defer { withExtendedLifetime(handlers) {} }
        do { try verifyInstall() } catch { note("Yükleme doğrulanamadı."); exit(78) }
        var blocked = Set<UInt64>()
        while !cancelled() {
            autoreleasepool {
                do {
                    guard let account = Account.console,
                          FileManager.default.fileExists(atPath:DriveApproval.directory + "/user-" + String(account.uid)) else { return }
                    let candidates = try MountTable.read().compactMap { try Target.candidate($0,account:account) }
                    guard candidates.count == 1, let t = candidates.first, !blocked.contains(t.registry) else { return }
                    try verifyInstall()
                    try Driver.check(load:true)
                    let mount = Mount(t)
                    blocked.insert(t.registry)
                    try mount.mount()
                    mount.supervise()
                    if mount.cleanDetach { blocked.remove(t.registry) }
                } catch { note("Yazma açılmadı • \(error)") }
            }
            sleep(4)
        }
    }
}
