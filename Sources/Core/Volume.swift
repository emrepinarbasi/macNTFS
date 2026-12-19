import Foundation

public enum AccessMode: String, Codable, Sendable {
    case readOnly, readWrite, unmounted, unknown
}

public enum PartitionAction: String, Sendable { case connect, disconnect }

public struct Volume: Identifiable, Equatable, Codable, Sendable {
    public var id: String { bsdName }
    public let bsdName: String
    public let name: String
    public let fileSystem: String
    public let mountPath: String?
    public let capacity: Int64
    public let available: Int64?
    public let isInternal: Bool?
    public let isPhysical: Bool
    public let access: AccessMode
    public let identity: String?
    public let mediaRegistryID: UInt64?
    public let approvalKey: String?

    public init(bsdName: String, name: String, fileSystem: String, mountPath: String?,
                capacity: Int64, available: Int64?, isInternal: Bool?, isPhysical: Bool,
                access: AccessMode, identity: String? = nil, mediaRegistryID: UInt64? = nil, approvalKey: String? = nil) {
        self.bsdName = bsdName; self.name = name; self.fileSystem = fileSystem
        self.mountPath = mountPath; self.capacity = capacity; self.available = available
        self.isInternal = isInternal; self.isPhysical = isPhysical; self.access = access
        self.identity = identity
        self.mediaRegistryID = mediaRegistryID; self.approvalKey = approvalKey
    }

    public static func isPhysicalBus(_ name: String) -> Bool {
        ["USB", "FireWire", "Thunderbolt", "SATA", "PCI-Express", "Secure Digital"].contains(name)
    }

    // Partition content such as Microsoft Basic Data does not prove NTFS: exFAT uses it too.
    public static func isNTFS(_ kind: String) -> Bool {
        ["ntfs", "ntfs-3g", "fusefs_ntfs", "ufsd_ntfs", "ufsd_ntfs3", "tuxera_ntfs"]
            .contains(kind.lowercased())
    }

    public var isNTFS: Bool { Self.isNTFS(fileSystem) }
    /// A partition stays visible while disconnected. Physical ejection is external only.
    public var visibleInDashboard: Bool {
        isNTFS && (isInternal == false || (isInternal == true && isPhysical))
    }
    public var partitionAction: PartitionAction? {
        guard isPhysical, isInternal != nil, Self.isValidPartition(bsdName),
              (mediaRegistryID ?? 0) > 0, isNTFS else { return nil }
        switch (access, mountPath) {
        case (.readOnly, .some), (.readWrite, .some): return .disconnect
        case (.unmounted, nil): return .connect
        default: return nil
        }
    }

    public var canEject: Bool {
        isInternal == false && isPhysical && Self.isValidPartition(bsdName)
    }

    public static func isValidPartition(_ name: String) -> Bool {
        name.range(of: #"^disk[0-9]+s[0-9]+$"#, options: .regularExpression) != nil
    }
    public static func wholeDiskBSDName(_ partition: String) -> String? {
        guard isValidPartition(partition), let delimiter = partition.lastIndex(of: "s") else { return nil }
        return String(partition[..<delimiter])
    }
}
