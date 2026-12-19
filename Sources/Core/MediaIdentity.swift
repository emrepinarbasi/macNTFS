import Foundation
import IOKit

public enum MediaIdentity {
    /// A kernel IOMedia instance changes on reattach even if UUID and BSD name
    /// are reused. Matching looks up the current service, not a cached DADisk.
    public static func registryID(for bsd: String) throws -> UInt64 {
        guard Volume.isValidPartition(bsd), let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsd) else { throw MountFailure.identityChanged }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { throw MountFailure.identityChanged }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS, id != 0 else { throw MountFailure.identityChanged }
        return id
    }
}
