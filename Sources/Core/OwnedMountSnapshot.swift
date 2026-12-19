import Foundation

public struct OwnedMountSnapshot: Sendable {
    public let request: MountRequest
    public let path: String
    public let sourceBSD: String
    public let readOnly: Bool
    public init(request: MountRequest, path: String, sourceBSD: String, readOnly: Bool) {
        self.request = request; self.path = path; self.sourceBSD = sourceBSD; self.readOnly = readOnly
    }
    /// Associate a physical VFS or synthetic FSKit mount only with the original stable identity.
    /// Other vendors' FUSE volumes and reused BSD device names stay untouched.
    public static func merge(_ volumes: [Volume], owned: [OwnedMountSnapshot]) -> [Volume] {
        let matching = owned.filter { mount in
            volumes.contains { $0.bsdName == mount.request.bsdName && $0.identity == mount.request.identity && $0.mediaRegistryID == mount.request.mediaRegistryID && $0.canEject }
        }
        let synthetic = Set(matching.map(\.sourceBSD)).subtracting(matching.map { $0.request.bsdName })
        return volumes.filter { !synthetic.contains($0.bsdName) }.map { volume in
            guard let mount = matching.first(where: { $0.request.bsdName == volume.bsdName && $0.request.identity == volume.identity && $0.request.mediaRegistryID == volume.mediaRegistryID }) else { return volume }
            return Volume(bsdName: volume.bsdName, name: volume.name, fileSystem: "ntfs-3g", mountPath: mount.path,
                          capacity: volume.capacity, available: volume.available, isInternal: volume.isInternal,
                          isPhysical: volume.isPhysical, access: mount.readOnly ? .readOnly : .readWrite, identity: volume.identity,
                          mediaRegistryID: volume.mediaRegistryID, approvalKey: volume.approvalKey)
        }
    }
}
