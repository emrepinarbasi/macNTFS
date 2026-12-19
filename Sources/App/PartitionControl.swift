import Foundation
import DiskArbitration
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

/// Non-privileged controls for ONE currently attached physical partition.
/// Writing remains exclusively the responsibility of an authorized service.
enum PartitionControl {
    private static let diskutil = URL(fileURLWithPath:"/usr/sbin/diskutil")
    private static func info(_ path: String) throws -> [String:Any] {
        let data = try ProcessRunner.run(diskutil, ["info","-plist",path])
        guard data.status == 0, let dict = try PropertyListSerialization.propertyList(
            from:data.output,format:nil) as? [String:Any] else { throw MountFailure.identityChanged }
        return dict
    }
    static func perform(_ volume: Volume) async throws {
        guard let action = volume.partitionAction, let id = volume.mediaRegistryID,
              let whole = Volume.wholeDiskBSDName(volume.bsdName),
              let stores = try info("/")["APFSPhysicalStores"] as? [[String:Any]],
              DriveApproval.excludesStartupDisk(volume.bsdName,stores:stores.map { $0["APFSPhysicalStore"] as? String ?? "" })
        else { throw MountFailure.unsafeDevice }
        let bsd = volume.bsdName, source = "/dev/"+bsd
        func match() throws {
            try Task.checkCancellation()
            guard try MediaIdentity.registryID(for:bsd) == id else { throw MountFailure.identityChanged }
        }
        try match()
        let d = try info(source)
        guard d["DeviceIdentifier"] as? String == bsd, d["DeviceNode"] as? String == source,
              d["ParentWholeDisk"] as? String == whole, d["WholeDisk"] as? Bool == false,
              d["Internal"] as? Bool == volume.isInternal, d["FilesystemType"] as? String == "ntfs",
              Volume.isPhysicalBus(d["BusProtocol"] as? String ?? ""),
              (d["MountPoint"] as? String ?? "") == (volume.mountPath ?? ""),
              let session = DASessionCreate(nil), let disk = DADiskCreateFromBSDName(nil,session,bsd),
              let details = DADiskCopyDescription(disk) as? [String:Any],
              DiskIdentity.identifier(in:details) == volume.identity else { throw MountFailure.identityChanged }
        let mounts = try MountTable.read().filter { $0.source == source || $0.point == volume.mountPath }
        switch action {
        case .connect:
            guard mounts.isEmpty else { throw MountFailure.stillMounted }
            try match()
            let result = try ProcessRunner.run(diskutil,["mount","readOnly",source])
            try match()
            guard result.status == 0 else { throw MountFailure.systemError }
            let current = try MountTable.read().filter { $0.source == source }
            guard current.count == 1, current[0].readOnly, current[0].kind == "ntfs" else { throw MountFailure.verificationFailed }
        case .disconnect:
            guard mounts.count == 1, let mounted = mounts.first, mounted.source == source,
                  mounted.point == volume.mountPath, mounted.point.hasPrefix("/Volumes/"),
                  mounted.readOnly == (volume.access == .readOnly),
                  mounted.kind == "ntfs" || mounted.kind == "macfuse" else { throw MountFailure.foreignDriver }
            try match()
            let result = try mounted.kind == "macfuse"
                ? ProcessRunner.run(URL(fileURLWithPath:"/sbin/umount"), [mounted.point])
                : ProcessRunner.run(diskutil, ["unmount",source])
            guard result.status == 0 else { throw MountFailure.busy }
            // A supervising engine may hold this claim through its post-unmount health check.
            for _ in 0..<80 {
                try match()
                if !DADiskIsClaimed(disk) { break }
                try await Task.sleep(nanoseconds:250_000_000)
            }
            try match()
            guard try MountTable.read().allSatisfy({$0.source != source && $0.point != mounted.point}) else {
                throw MountFailure.stillMounted
            }
        }
    }
}
