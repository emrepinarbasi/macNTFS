import Foundation
import Darwin

/// The helper and desktop process must independently choose the same backend.
/// Never retry a failed mount with a different driver.
public enum MacFUSEBackend: String, Codable, Sendable {
    case vfs
    case fsKit = "fskit"

    public static let requiredVersion = "5.5.0"

    static func select(major: Int, minor: Int, nativeIntel: Bool) -> Self? {
        guard major > 15 || (major == 15 && minor >= 4) else { return nil }
        return major == 15 && nativeIntel ? .vfs : .fsKit
    }

    public static var current: Self? {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(x86_64)
        var translated: Int32 = 0
        var length = MemoryLayout.size(ofValue: translated)
        let result = sysctlbyname("sysctl.proc_translated", &translated, &length, nil, 0)
        let nativeIntel = result == 0 ? translated == 0 : errno == ENOENT
        #else
        let nativeIntel = false
        #endif
        return select(major: os.majorVersion, minor: os.minorVersion, nativeIntel: nativeIntel)
    }

    /// Read kernel registration and version without asking macFUSE to load anything.
    public static var loadedVFSVersion: String? {
        var config = vfsconf()
        guard getvfsbyname("macfuse", &config) == 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 64)
        var size = buffer.count
        guard sysctlbyname("vfs.generic.macfuse.version.number", &buffer, &size, nil, 0) == 0,
              size > 1, size <= buffer.count, buffer[size - 1] == 0 else { return nil }
        return String(bytes: buffer.prefix(size - 1), encoding: .utf8)
    }

    public func options(uid: uid_t, gid: gid_t) -> String {
        let common = "default_permissions,uid=\(uid),gid=\(gid),umask=077"
        switch self {
        case .vfs:
            // auto_xattr delegates FinderInfo to macFUSE. NTFS-3G returns
            // EOPNOTSUPP (102) here, which breaks Finder enumeration and copy.
            // Keep NTFS-3G's default fixed-owner chmod/chown semantics for
            // copy tools, without the other defaults allow_other and nonempty.
            return "no_def_opts,silent,auto_xattr,no_detach,local,norecover,nosuid,nodev,noexec," + common
        case .fsKit:
            return "no_detach,backend=fskit,local,norecover,nosuid,nodev," + common
        }
    }

    public func accepts(source: String, partition: String) -> Bool {
        guard Volume.isValidPartition(partition), source.hasPrefix("/dev/"),
              Volume.isValidPartition(String(source.dropFirst(5))) else { return false }
        let sameDevice = source == "/dev/" + partition
        return self == .vfs ? sameDevice : !sameDevice
    }

    /// VFS exposes the original partition. FSKit publishes a separate disk image.
    public func verifies(_ disk: [String: Any], source: String, partition: String, point: String) -> Bool {
        guard accepts(source: source, partition: partition), disk["DeviceNode"] as? String == source,
              disk["MountPoint"] as? String == point, disk["WritableVolume"] as? Bool == true,
              let bus = disk["BusProtocol"] as? String else { return false }
        switch self {
        case .fsKit: return bus == "Disk Image"
        case .vfs:
            return disk["Internal"] as? Bool == false && Volume.isPhysicalBus(bus)
        }
    }
}
