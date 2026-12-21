import Foundation
import Darwin

// This binary never has a setuid bit. Only launchd starts the supervisor as root.
// The subprocess inherits FD 3, drops *all* group and user privileges before
// entering either NTFS executable, and accepts no user-specified program or flags.
func worker(_ kind: String, _ name: String, _ uid: String, _ token: String) -> Never {
    guard let account = Account.console, String(account.uid) == uid, UUID(uuidString:token) != nil else { _exit(77) }
    let owner = account.uid, group = account.gid, point = "/Volumes/MacNTFS-" + token
    guard getuid() == 0, geteuid() == 0, Volume.isValidPartition(name),
          kind == "--health" || kind == "--engine",
          fcntl(3,F_GETFL) & O_ACCMODE == (kind == "--health" ? O_RDONLY : O_RDWR),
          setgroups(0,nil) == 0, setgid(group) == 0, setuid(owner) == 0,
          getuid() == owner, geteuid() == owner, getgid() == group, getegid() == group
    else { _exit(77) }
    if kind == "--health" {
        _exit(run_ntfs(healthTool, "/dev/"+name, nil, nil))
    }
    let options = MacFUSEBackend.vfs.options(uid:owner,gid:group) + ",volname=NTFS-\(name)"
    _exit(run_ntfs(engine, "/dev/"+name, point, options))
}
final class Child {
    private let pid: pid_t
    private var diagnostics: Pipe?
    private(set) var status: Int32?
    init(_ t: Target, writable: Bool, output: Int32 = -1) throws {
        let fd = try t.openChecked(writable ? O_RDWR : O_RDONLY)
        defer { close(fd) }
        var files: posix_spawn_file_actions_t?
        var attr: posix_spawnattr_t?
        try require(posix_spawn_file_actions_init(&files)==0,"spawn actions")
        defer { posix_spawn_file_actions_destroy(&files) }
        try require(posix_spawnattr_init(&attr)==0,"spawn attributes")
        defer { posix_spawnattr_destroy(&attr) }
        try require(posix_spawnattr_setflags(&attr,Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))==0,"FD policy")
        // Keep stderr for launch diagnostics, never pass the root log handle.
        if writable {
            let channel = Pipe()
            diagnostics = channel
            try require(posix_spawn_file_actions_adddup2(&files,channel.fileHandleForWriting.fileDescriptor,2)==0,"diagnostic pipe")
        }
        for n: Int32 in 0...2 where n != 2 || !writable {
            let result = n == 1 && output >= 0 ? posix_spawn_file_actions_adddup2(&files,output,n) :
                posix_spawn_file_actions_addopen(&files,n,"/dev/null",n == 0 ? O_RDONLY : O_WRONLY,0)
            try require(result == 0, "stdio isolation")
        }
        let result = fd == 3 ? posix_spawn_file_actions_addinherit_np(&files,fd) : posix_spawn_file_actions_adddup2(&files,fd,3)
        try require(result == 0, "device FD")
        var args = [service,writable ? "--engine" : "--health",t.bsd,String(t.account.uid),String(t.point.suffix(36))].map { (value: String) in strdup(value) } + [nil]
        var env = ["LANG=en_US.UTF-8","HOME=/var/empty","PATH=/usr/bin:/bin:/usr/sbin:/sbin","MACNTFS_DEVICE_FD=3"].map { (value: String) in strdup(value) } + [nil]
        defer { for s in args + env { free(s) } }
        var child: pid_t = 0
        try require(posix_spawn(&child,service,&files,&attr,&args,&env)==0,"spawn")
        pid = child
        if let channel = diagnostics {
            try? channel.fileHandleForWriting.close()
            let input = channel.fileHandleForReading
            DispatchQueue.global().async {
                var left = 1800
                while true {
                    let data = input.readData(ofLength:1024)
                    if data.isEmpty { break }
                    guard left > 0 else {continue}
                    let bytes = data.prefix(left)
                    left -= bytes.count
                    let text = String(decoding:bytes,as:UTF8.self)
                    for line in text.split(separator:"\n") { note("ntfs-3g: " + line) }
                }
            }
        }
    }
    func alive() -> Bool {
        if status != nil { return false }
        var code: Int32 = 0
        let result = waitpid(pid,&code,WNOHANG)
        if result == pid { status = code; return false }
        if result < 0 && errno == ECHILD { status = -1; return false }
        return true
    }
    func wait(_ seconds: Int) -> Bool {
        for _ in 0..<(seconds*10) {
            if !alive() {return true}
            usleep(100000)
        }
        return !alive()
    }
    func terminateAfterProofOfAbsence() {
        if alive() { kill(pid,SIGTERM) }
    }
}
func checkHealth(_ t: Target) throws {
    let pipe = Pipe()
    let p = try Child(t,writable:false,output:pipe.fileHandleForWriting.fileDescriptor)
    try pipe.fileHandleForWriting.close()
    guard p.wait(25) else {
        p.terminateAfterProofOfAbsence()
        throw Refusal("health timed out")
    }
    let result = pipe.fileHandleForReading.readData(ofLength:4096)
    let report = try EngineHealthReport.decode(result,expectedVersion:"2026.9.28")
    try require(p.status == 0 && report.health == .clean && report.errorNumber == 0 && report.readOnly,"NTFS is not clean")
    note("NTFS health clean (read-only FD)")
}
