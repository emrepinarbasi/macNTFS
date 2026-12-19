import Foundation

/// Main-actor owned scheduling state. Presence, power epochs and attempt IDs
/// are separate so a stale result cannot belong to a reattached disk.
public struct AutomaticMountLifecycle: Sendable {
    public struct Ticket: Equatable, Sendable {
        public let request: MountRequest
        public let operationID: UUID
        fileprivate let attachment: UUID
        fileprivate let power: UUID
    }
    private struct Key: Hashable, Sendable { let bsd: String; let identity: String }
    private struct Entry: Sendable {
        let attachment = UUID()
        var volume: Volume
        var attempted = false
        var suppressed = false
        var retries = 0
        var retryAt: TimeInterval = 0
    }
    private var entries: [Key: Entry] = [:]
    private var freshVolumes = false
    private var backendReady = false
    public private(set) var powerGeneration = UUID()
    public private(set) var sleeping = false
    public private(set) var active: Ticket?
    public init() {}
    public var ready: Bool { !sleeping && freshVolumes && backendReady }
    public var needsFreshDiscovery: Bool { !freshVolumes }
    public func attachmentID(for request: MountRequest) -> UUID? {
        guard let entry = entries[Key(bsd: request.bsdName, identity: request.identity)],
              entry.volume.mediaRegistryID == request.mediaRegistryID else { return nil }
        return entry.attachment
    }
    public func hasReplacement(for request: MountRequest, attachment: UUID) -> Bool {
        entries.contains { key, value in key.bsd == request.bsdName && (key.identity != request.identity || value.attachment != attachment) }
    }

    public mutating func observe(_ volumes: [Volume]) {
        var current: [Key: Entry] = [:]
        for volume in volumes where volume.canEject {
            guard let identity = volume.identity, !identity.isEmpty else { continue }
            let key = Key(bsd: volume.bsdName, identity: identity)
            let previous = entries[key].flatMap { $0.volume.mediaRegistryID == volume.mediaRegistryID ? $0 : nil }
            var entry = previous ?? Entry(volume: volume)
            entry.volume = volume; current[key] = entry
        }
        entries = current
        if !sleeping { freshVolumes = true }
    }
    public mutating func detach(bsd: String, identity: String?, mediaRegistryID: UInt64? = nil) {
        entries = entries.filter {
            $0.key.bsd != bsd || (identity != nil && $0.key.identity != identity)
                || (mediaRegistryID != nil && $0.value.volume.mediaRegistryID != mediaRegistryID)
        }
    }
    public mutating func sleep() {
        guard !sleeping else { return }
        sleeping = true; powerGeneration = UUID(); freshVolumes = false; backendReady = false
    }
    public mutating func wake() {
        guard sleeping else { return }
        sleeping = false; powerGeneration = UUID(); freshVolumes = false; backendReady = false
        retry(resetSuppression: false)
    }
    @discardableResult public mutating func backend(_ ready: Bool, generation: UUID) -> Bool {
        guard generation == powerGeneration, !sleeping else { return false }
        backendReady = ready; return true
    }
    public mutating func retry(resetSuppression: Bool = true) {
        for key in Array(entries.keys) {
            entries[key]?.attempted = false; entries[key]?.retries = 0; entries[key]?.retryAt = 0
            if resetSuppression { entries[key]?.suppressed = false }
        }
    }
    // A partition toggle must not change the state of another partition on the same disk.
    public mutating func manualDisconnect(_ volume: Volume, disconnected: Bool) {
        guard let id = volume.identity, let media = volume.mediaRegistryID else { return }
        let key = Key(bsd: volume.bsdName, identity: id)
        guard var entry = entries[key], entry.volume.mediaRegistryID == media else { return }
        entry.suppressed = disconnected
        if !disconnected { entry.attempted = false; entry.retryAt = 0; entry.retries = 0 }
        entries[key] = entry
    }
    public mutating func suppressEject(of volume: Volume) {
        guard let whole = Volume.wholeDiskBSDName(volume.bsdName) else { return }
        for key in Array(entries.keys) where Volume.wholeDiskBSDName(key.bsd) == whole {
            entries[key]?.suppressed = true
        }
    }
    private func unique(_ identity: String) -> Bool { entries.keys.filter { $0.identity == identity }.count == 1 }
    public func isCurrent(_ ticket: Ticket) -> Bool {
        guard !sleeping, ticket.power == powerGeneration,
              let entry = entries[Key(bsd: ticket.request.bsdName, identity: ticket.request.identity)] else { return false }
        return entry.attachment == ticket.attachment && !entry.suppressed && unique(ticket.request.identity)
    }
    private func eligible(_ entry: Entry, only approvedKeys: Set<String>?) -> Bool {
        if let approvedKeys {
            guard let key = entry.volume.approvalKey, approvedKeys.contains(key),
                  entry.volume.fileSystem.lowercased() == "ntfs", entry.volume.access == .readOnly,
                  entry.volume.mountPath != nil else { return false }
        }
        return entry.volume.isNTFS && (entry.volume.mediaRegistryID ?? 0) > 0
            && (entry.volume.access == .readOnly || entry.volume.access == .unmounted) && !entry.attempted && !entry.suppressed
            && entry.volume.identity.map(unique) == true
    }
    public mutating func next(now: TimeInterval, only approvedKeys: Set<String>? = nil) -> Ticket? {
        guard ready, active == nil else { return nil }
        let keys = entries.keys.sorted { $0.bsd < $1.bsd }
        guard let key = keys.first(where: { key in
            guard let entry = entries[key] else { return false }
            return eligible(entry, only: approvedKeys) && entry.retryAt <= now
        }), var entry = entries[key] else { return nil }
        entry.attempted = true; entries[key] = entry
        let ticket = Ticket(request: MountRequest(bsdName: key.bsd, identity: key.identity, mediaRegistryID: entry.volume.mediaRegistryID),
                            operationID: UUID(), attachment: entry.attachment, power: powerGeneration)
        active = ticket; return ticket
    }
    /// Return true only when the UI may publish this result for this attachment.
    @discardableResult public mutating func complete(_ ticket: Ticket, outcome: MountOutcome, now: TimeInterval) -> Bool {
        guard active?.operationID == ticket.operationID else { return false }
        active = nil
        let current = isCurrent(ticket)
        let key = Key(bsd: ticket.request.bsdName, identity: ticket.request.identity)
        if var entry = entries[key], entry.attachment == ticket.attachment {
            if current { entry.attempted = true }
            if !current { entry.attempted = false }
            else if outcome.failure == .busy || outcome.failure == .cancelled || outcome.failure == .backendUnavailable {
                let delays: [TimeInterval] = [1, 3, 8]
                if entry.retries < delays.count {
                    entry.retryAt = now + delays[entry.retries]; entry.retries += 1; entry.attempted = false
                }
            }
            entries[key] = entry
        }
        if current && outcome.failure == .backendUnavailable { backendReady = false }
        return current
    }
    public func nextDelay(now: TimeInterval, only approvedKeys: Set<String>? = nil) -> TimeInterval? {
        guard ready, active == nil else { return nil }
        return entries.values.filter { eligible($0, only: approvedKeys) }.map { max(0, $0.retryAt - now) }.min()
    }
}
