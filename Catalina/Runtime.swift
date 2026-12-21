import Foundation
import Darwin

enum MountFailure: Error {
    case identityChanged, unsafeDevice, verificationFailed, healthUnknown, validationRequired
    case systemError, busy, stillMounted, foreignDriver, backendUnavailable
}
struct Refusal: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}
func require(_ ok: Bool, _ reason: String) throws { if !ok { throw Refusal(reason) } }
func note(_ message: String) { NSLog("MacNTFS Catalina %@", message) }

enum WriteSetup {
    static let installedPath = "/Library/Application Support/MacNTFS-Catalina/MacNTFS.app"
}
let service = WriteSetup.installedPath + "/Contents/Library/HelperTools/" + HelperConnection.serviceName
let healthTool = WriteSetup.installedPath + "/Contents/Resources/Engine/macntfs-health"
let engine = WriteSetup.installedPath + "/Contents/Resources/Engine/ntfs-3g"
let daemon = "/Library/LaunchDaemons/" + HelperConnection.daemonPlist
let daemonSource = WriteSetup.installedPath + "/Contents/Library/LaunchDaemons/" + HelperConnection.daemonPlist

@discardableResult
func command(_ path: String, _ args: [String]) throws -> Data {
    let r = try ProcessRunner.run(URL(fileURLWithPath:path), args, timeout: 30)
    try require(r.status == 0, URL(fileURLWithPath:path).lastPathComponent + " • " + String(r.status))
    return r.output
}
func protected(_ path: String) throws {
    var url = URL(fileURLWithPath:path)
    while url.path != "/" {
        var s = stat()
        try require(lstat(url.path,&s) == 0 && s.st_uid == 0 && (s.st_mode & 0o022) == 0 &&
                    (s.st_mode & S_IFMT) != S_IFLNK, "Güvenli olmayan yol • " + url.path)
        url.deleteLastPathComponent()
    }
}
func verify(_ path: String, _ id: String, _ team: String) throws {
    try protected(path)
    try command("/usr/bin/codesign",["--verify","--strict","--all-architectures",
        "-R="+HelperConnection.requirement(identifier:id,team:team),path])
}
func verifyInstall() throws {
    guard let team = HelperConnection.ownTeam() else { throw MountFailure.verificationFailed }
    try verify(WriteSetup.installedPath,HelperConnection.appIdentifier,team)
    try verify(service,HelperConnection.serviceName,team)
    try verify(engine,"org.macntfs.engine",team)
    try verify(healthTool,"org.macntfs.health",team)
    try protected(daemon)
    try protected(daemonSource)
    try require(try Data(contentsOf: URL(fileURLWithPath:daemon)) == Data(contentsOf: URL(fileURLWithPath:daemonSource)),"Hizmet kaydı değişti.")
}

enum Driver {
    static let folder = "/Library/Filesystems/macfuse.fs"
    static let resources = folder + "/Contents/Resources/"
    static let vendor = "3T5GSNBU6W"
    static var version: String? {
        guard let data = try? Data(contentsOf:URL(fileURLWithPath:folder + "/Contents/Info.plist")),
              let dict = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any] else { return nil }
        return dict["CFBundleVersion"] as? String
    }
    static func allowed(_ version: String?, major: Int) -> Bool {
        version == "4.10.2" || (major >= 12 && version == "5.5.0")
    }
    static var ready: Bool {
        guard let v = version, MacFUSEBackend.current == .vfs else { return false }
        return allowed(v,major:ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
            && MacFUSEBackend.loadedVFSVersion == v
    }
    static func check(load: Bool) throws {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        guard MacFUSEBackend.current == .vfs, let v = version, allowed(v,major:major)
        else { throw Refusal("Uyumlu bir macFUSE sürümü gerekiyor. Mevcut sürüm korunuyor.") }
        let ext = folder + "/Contents/Extensions/" + (major == 10 ? "10.15" : String(major)) + "/macfuse.kext"
        let path = URL(fileURLWithPath:ext).resolvingSymlinksInPath().path
        try require(path.hasPrefix(folder + "/Contents/Extensions/"),"Sürücü yolu geçersiz.")
        try protected(path)
        try command("/usr/bin/codesign",["--verify","--strict","-R=anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\"",path])
        try verify(folder,"io.macfuse.filesystems.fs.macfuse",vendor)
        try verify("/usr/local/lib/libfuse.2.dylib","libfuse.2",vendor)
        try verify(resources + "mount_macfuse","mount_macfuse",vendor)
        try verify(resources + "load_macfuse","load_macfuse",vendor)
        if load && MacFUSEBackend.loadedVFSVersion == nil {
            if v == "4.10.2" {
                try command(resources + "load_macfuse",[])
            } else {
                let cli = resources + "macfuse.app/Contents/MacOS/macfuse"
                try verify(cli,"io.macfuse.app",vendor)
                try command(cli,["kernel-extension","--output","json","load"])
            }
            for _ in 0..<20 where !ready { usleep(250000) }
        }
        try require(ready && version == v,"macFUSE için sistem onayı veya yeniden başlatma gerekiyor.")
    }
}

// macFUSE may replace the filesystem name reported by Disk Arbitration.
// Only recognize this app's unique VFS mount format, never every FUSE volume.
func legacyMount(_ m: MountedFileSystem, bsd: String) -> Bool {
    let prefix = "/Volumes/MacNTFS-"
    guard m.kind == "macfuse", !m.readOnly, m.source == "/dev/" + bsd,
          Volume.isValidPartition(bsd), m.point.hasPrefix(prefix) else { return false }
    let token = String(m.point.dropFirst(prefix.count))
    return UUID(uuidString:token)?.uuidString == token
}
