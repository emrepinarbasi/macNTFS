import Foundation

public struct OwnedEjectLease: Sendable {
    public let request: MountRequest
    public let uid: UInt32
    public init(request: MountRequest, uid: UInt32) { self.request = request; self.uid = uid }
}
public enum OwnedEjectPlan {
    /// Physical ejection affects every partition. Check ownership of all
    /// sibling engines before closing even the first of them.
    public static func select(_ request: MountRequest, leases: [OwnedEjectLease], uid: UInt32) throws -> [MountRequest] {
        guard let whole = Volume.wholeDiskBSDName(request.bsdName) else { throw MountFailure.invalidRequest }
        if leases.contains(where: { $0.request.bsdName == request.bsdName && ($0.request.identity != request.identity || $0.request.mediaRegistryID != request.mediaRegistryID) }) {
            throw MountFailure.identityChanged
        }
        let siblings = leases.filter { Volume.wholeDiskBSDName($0.request.bsdName) == whole }
        guard siblings.allSatisfy({ $0.uid == uid }) else { throw MountFailure.unsafeDevice }
        return siblings.map(\.request).sorted { $0.bsdName < $1.bsdName }
    }
}
