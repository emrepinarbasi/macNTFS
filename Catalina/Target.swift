import Foundation
import DiskArbitration
import SystemConfiguration
import Darwin

struct Account: Equatable {
    let uid: uid_t
    let gid: gid_t
    static var console: Account? {
        var uid: uid_t = 0, gid: gid_t = 0
        guard let user = SCDynamicStoreCopyConsoleUser(nil,&uid,&gid) as String?,
              uid >= 501, gid > 0, let account = getpwuid(uid),
              account.pointee.pw_gid == gid, String(cString:account.pointee.pw_name) == user else { return nil }
        return Account(uid:uid,gid:gid)
    }
}
func diskInfo(_ path: String) throws -> [String:Any] {
    let data = try command("/usr/sbin/diskutil",["info","-plist",path])
    guard let dict = try PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any] else {
        throw MountFailure.identityChanged
    }
    return dict
}
struct Target {
    let bsd: String
    let registry: UInt64
    let key: String
    let account: Account
    let originalPoint: String
    let point: String
    var path: String { "/dev/" + bsd }
    var approved: Bool { account == Account.console && DriveApproval.granted(key,uid:account.uid) }

    static func candidate(_ m: MountedFileSystem, account: Account) throws -> Target? {
        guard m.readOnly, m.kind == "ntfs", m.source.hasPrefix("/dev/"), m.point.hasPrefix("/Volumes/") else { return nil }
        let name = String(m.source.dropFirst(5))
        guard Volume.isValidPartition(name), let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil,session,name),
              let d = DADiskCopyDescription(disk) as? [String:Any],
              let hash = DriveApproval.key(description:d,identity:DiskIdentity.identifier(in:d),uid:account.uid),
              DriveApproval.granted(hash,uid:account.uid) else { return nil }
        return Target(bsd:name,registry:try MediaIdentity.registryID(for:name),key:hash,account:account,
                      originalPoint:m.point,point:"/Volumes/MacNTFS-" + UUID().uuidString)
    }
    func identity() throws {
        guard try MediaIdentity.registryID(for:bsd) == registry, let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil,session,bsd),
              let d = DADiskCopyDescription(disk) as? [String:Any],
              let id = DiskIdentity.identifier(in:d),
              DriveApproval.key(description:d,identity:id,uid:account.uid) == key else { throw MountFailure.identityChanged }
        for other in try FileManager.default.contentsOfDirectory(atPath:"/dev") where other != bsd && Volume.isValidPartition(other) {
            if let disk = DADiskCreateFromBSDName(nil,session,other),
               let details = DADiskCopyDescription(disk) as? [String:Any], DiskIdentity.identifier(in:details) == id {
                throw Refusal("Çakışan disk kimliği")
            }
        }
    }
    static func eligible(_ d: [String:Any], bsd: String, stores: [String]) -> Bool {
        guard let whole = Volume.wholeDiskBSDName(bsd), DriveApproval.excludesStartupDisk(bsd,stores:stores),
              d["DeviceIdentifier"] as? String == bsd, d["DeviceNode"] as? String == "/dev/"+bsd,
              d["ParentWholeDisk"] as? String == whole, d["WholeDisk"] as? Bool == false,
              d["FilesystemType"] as? String == "ntfs", d["Internal"] as? Bool == false,
              d["WritableMedia"] as? Bool == true, Volume.isPhysicalBus(d["BusProtocol"] as? String ?? "") else { return false }
        return true
    }
    func geometry(native: Bool) throws {
        try identity()
        let d = try diskInfo(path)
        guard let root = try diskInfo("/")["APFSPhysicalStores"] as? [[String:Any]],
              Self.eligible(d,bsd:bsd,stores:root.map { $0["APFSPhysicalStore"] as? String ?? "" }),
              let whole = Volume.wholeDiskBSDName(bsd) else { throw MountFailure.unsafeDevice }
        let parent = try diskInfo(whole)
        guard parent["VirtualOrPhysical"] as? String == "Physical", parent["Internal"] as? Bool == false,
              parent["SMARTStatus"] as? String != "Failing" else { throw MountFailure.unsafeDevice }
        let mounts = try MountTable.read().filter { $0.source == path || $0.point == point }
        if native {
            guard mounts.count == 1, mounts[0].source == path, mounts[0].kind == "ntfs",
                  mounts[0].readOnly, mounts[0].point == originalPoint, d["MountPoint"] as? String == originalPoint
            else { throw MountFailure.foreignDriver }
        } else {
            guard mounts.isEmpty, (d["MountPoint"] as? String ?? "").isEmpty else { throw MountFailure.stillMounted }
        }
        try identity()
    }
    func openChecked(_ mode: Int32) throws -> Int32 {
        try identity()
        guard mode == O_RDONLY || (mode == O_RDWR && approved && Driver.ready) else { throw MountFailure.unsafeDevice }
        let fd = open(path,mode | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 3 else { throw Refusal("Disk açılamadı") }
        do {
            var link = stat(), opened = stat()
            guard lstat(path,&link)==0, fstat(fd,&opened)==0, opened.st_mode & S_IFMT == S_IFBLK,
                  link.st_rdev == opened.st_rdev, link.st_dev == opened.st_dev, link.st_ino == opened.st_ino,
                  try MountTable.read().allSatisfy({ $0.source != path && $0.point != point })
            else { throw MountFailure.identityChanged }
            try identity()
            return fd
        } catch { close(fd); throw error }
    }
}
