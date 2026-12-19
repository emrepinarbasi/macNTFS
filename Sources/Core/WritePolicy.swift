import Foundation

public enum NTFSHealth: String, Codable, Sendable {
    case unknown, clean, dirty, hibernated, damaged
}

public enum WriteBlock: String, Codable, Sendable {
    case disabled, notNTFS, invalidDevice, internalOrUnknownDevice, virtualDevice
    case driverUnavailable, helperUnavailable, healthUnknown, unsafeVolume, mountedByAnotherDriver
}

public struct WritePreflight: Sendable {
    public let automaticEnabled: Bool
    public let verifiedDriver: Bool
    public let authenticatedHelper: Bool
    public let health: NTFSHealth

    public init(automaticEnabled: Bool, verifiedDriver: Bool, authenticatedHelper: Bool, health: NTFSHealth) {
        self.automaticEnabled = automaticEnabled; self.verifiedDriver = verifiedDriver
        self.authenticatedHelper = authenticatedHelper; self.health = health
    }
}

public enum WritePolicy {
    /// Pure preflight only. An allowed result is NOT authority to mount.
    /// The future helper must revalidate identity, health and exclusive ownership atomically.
    public static func blocks(for volume: Volume, preflight: WritePreflight) -> [WriteBlock] {
        var reasons: [WriteBlock] = []
        if !preflight.automaticEnabled { reasons.append(.disabled) }
        if !volume.isNTFS { reasons.append(.notNTFS) }
        if !Volume.isValidPartition(volume.bsdName) { reasons.append(.invalidDevice) }
        if volume.isInternal != false { reasons.append(.internalOrUnknownDevice) }
        if !volume.isPhysical { reasons.append(.virtualDevice) }
        if !preflight.verifiedDriver { reasons.append(.driverUnavailable) }
        if !preflight.authenticatedHelper { reasons.append(.helperUnavailable) }
        switch preflight.health {
        case .unknown: reasons.append(.healthUnknown)
        case .dirty, .hibernated, .damaged: reasons.append(.unsafeVolume)
        case .clean: break
        }
        if volume.mountPath != nil || volume.access != .unmounted {
            reasons.append(.mountedByAnotherDriver)
        }
        return reasons
    }
}
