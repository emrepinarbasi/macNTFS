import Foundation

/// A reused BSD name cannot get a second claim while an old writer's teardown
/// is unresolved. Releasing the old DADisk must never unclaim a replacement.
public struct ClaimLedger: Sendable {
    private var requests: [String: MountRequest] = [:]
    public init() {}
    public mutating func reserve(_ request: MountRequest) throws {
        guard requests[request.identity] == nil,
              !requests.values.contains(where: { $0.bsdName == request.bsdName }) else { throw MountFailure.busy }
        requests[request.identity] = request
    }
    public mutating func release(_ identity: String) { requests.removeValue(forKey: identity) }
    public func blocksEject(of bsd: String) -> Bool {
        requests.values.contains { $0.bsdName == bsd || Volume.wholeDiskBSDName($0.bsdName) == bsd }
    }
}
