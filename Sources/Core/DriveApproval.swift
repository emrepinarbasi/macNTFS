import Foundation
import CryptoKit
import DiskArbitration

/// Opt-in for ONE external partition. No BSD name, display label, or IPC-supplied
/// path is accepted as a persistent approval. Recompute from Disk Arbitration at both ends.
public enum DriveApproval {
    public static let directory = "/Library/Application Support/MacNTFS/DriveApprovals"
    public static func key(description d: [String: Any], identity: String?, uid: uid_t) -> String? {
        guard let backend = MacFUSEBackend.current,
              d[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
              d[kDADiskDescriptionMediaWholeKey as String] as? Bool == false,
              d[kDADiskDescriptionMediaWritableKey as String] as? Bool == true,
              let identity, let size = (d[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value,
              let bus = d[kDADiskDescriptionDeviceProtocolKey as String] as? String else { return nil }
        let arch: String
        #if arch(arm64)
        arch = "arm64"
        #else
        arch = "x86_64"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return key(identity: identity, size: size, bus: bus, uid: uid, backend: backend, arch: arch, osMajor: os.majorVersion)
    }

    static func key(identity: String, size: Int64, bus: String, uid: uid_t, backend: MacFUSEBackend,
                    arch: String, osMajor: Int) -> String? {
        let parts = identity.split(separator:":", omittingEmptySubsequences:false)
        guard parts.count == 2, ["volume","media"].contains(String(parts[0])),
              let uuid = UUID(uuidString:String(parts[1])), uuid.uuidString != "00000000-0000-0000-0000-000000000000",
              uid >= 501, size > 0, Volume.isPhysicalBus(bus), ["x86_64","arm64"].contains(arch),
              osMajor >= 15 else { return nil }
        let scope = ["MacNTFS-10","2026.9.28", MacFUSEBackend.requiredVersion,
                     backend.rawValue,arch,String(osMajor),String(uid),String(parts[0]),uuid.uuidString,String(size),bus]
        return SHA256.hash(data:Data(scope.joined(separator:"|").utf8)).map { String(format:"%02x",$0) }.joined()
    }

    public static func validKey(_ key: String) -> Bool {
        key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func matches(_ stored: Data, key: String) -> Bool {
        validKey(key) && stored == Data(key.utf8)
    }

    public static func granted(_ key: String, uid: uid_t = geteuid()) -> Bool {
        guard uid >= 501, validKey(key) else { return false }
        var dir = URL(fileURLWithPath: directory)
        while dir.path != "/" {
            var s = stat()
            guard lstat(dir.path,&s) == 0, s.st_mode & S_IFMT == S_IFDIR,
                  s.st_uid == 0, s.st_mode & 0o022 == 0 else { return false }
            dir.deleteLastPathComponent()
        }
        var item = stat()
        let path = directory + "/user-\(uid)"
        guard lstat(path,&item) == 0, item.st_mode & S_IFMT == S_IFREG, item.st_uid == 0,
              item.st_nlink == 1, item.st_mode & 0o022 == 0, item.st_size == 64,
              let stored = try? Data(contentsOf: URL(fileURLWithPath:path)) else { return false }
        return matches(stored, key:key)
    }

    public static func selectable(_ volume: Volume, among all: [Volume]) -> Bool {
        guard volume.canEject, volume.fileSystem.lowercased() == "ntfs", volume.access == .readOnly,
              volume.mountPath != nil, let identity = volume.identity, (volume.mediaRegistryID ?? 0) > 0,
              let key = volume.approvalKey, validKey(key) else { return false }
        return all.filter { $0.identity == identity || $0.approvalKey == key }.count == 1
    }

    public static func excludesStartupDisk(_ bsd: String, stores: [String]) -> Bool {
        guard let whole = Volume.wholeDiskBSDName(bsd), !stores.isEmpty else { return false }
        return stores.allSatisfy {
            guard let disk = Volume.wholeDiskBSDName($0) else { return false }
            return disk != whole
        }
    }
}
