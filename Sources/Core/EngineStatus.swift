import Foundation

public struct EngineHealthReport: Codable, Sendable {
    public let schemaVersion: Int
    public let engineVersion: String
    public let health: NTFSHealth
    public let readOnly: Bool
    public let errorNumber: Int

    public static func decode(_ data: Data, expectedVersion: String) throws -> EngineHealthReport {
        let report = try JSONDecoder().decode(Self.self, from: data)
        guard report.schemaVersion == 1, report.readOnly, report.engineVersion == expectedVersion,
              report.health != .clean || report.errorNumber == 0 else {
            throw MountFailure.healthUnknown
        }
        return report
    }
}

public struct EngineValidation: Codable, Sendable {
    public let engineVersion: String
    public let fuseVersion: String
    public let macOSMajor: Int
    public let physicalWriteValidated: Bool
    public let architecture: String
    // Validation records predating VFS covered FSKit only.
    public let backend: MacFUSEBackend?
    public func supports(osMajor: Int, arch: String, fuse: String, selected: MacFUSEBackend = .fsKit) -> Bool {
        physicalWriteValidated && (backend ?? .fsKit) == selected && engineVersion == "2026.9.28" && fuseVersion == fuse
            && macOSMajor == osMajor && architecture == arch
    }
}

/// A signed build can carry independently proven configurations for different Macs.
/// Legacy single-record files still decode. Conflicting records cannot grant access.
public struct EngineValidations: Decodable, Sendable {
    public let records: [EngineValidation]
    private enum Keys: String, CodingKey { case schemaVersion, records }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        if fields.contains(.records) || fields.contains(.schemaVersion) {
            guard try fields.decode(Int.self, forKey: .schemaVersion) == 1 else {
                throw MountFailure.validationRequired
            }
            records = try fields.decode([EngineValidation].self, forKey: .records)
        } else {
            records = [try EngineValidation(from: decoder)]
        }
    }

    public func supports(osMajor: Int, arch: String, fuse: String, selected: MacFUSEBackend) -> Bool {
        let matches = records.filter {
            $0.macOSMajor == osMajor && $0.architecture == arch && $0.fuseVersion == fuse &&
            $0.engineVersion == "2026.9.28" && ($0.backend ?? .fsKit) == selected
        }
        return matches.count == 1 && matches[0].supports(osMajor: osMajor, arch: arch, fuse: fuse, selected: selected)
    }
}
