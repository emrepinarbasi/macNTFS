import Foundation
import DiskArbitration

enum DiskIdentity {
    /// CFUUID is not toll-free bridged to Foundation.UUID. Decode it explicitly.
    static func identifier(in description: [String: Any]) -> String? {
        for (prefix, key) in [("media", kDADiskDescriptionMediaUUIDKey),
                              ("volume", kDADiskDescriptionVolumeUUIDKey)] {
            guard let value = description[key as String] else { continue }
            let cfValue = value as CFTypeRef
            guard CFGetTypeID(cfValue) == CFUUIDGetTypeID() else { continue }
            let uuid = unsafeBitCast(cfValue, to: CFUUID.self)
            if let string = CFUUIDCreateString(nil, uuid) as String? {
                return "\(prefix):\(string)"
            }
        }
        return nil
    }
}
