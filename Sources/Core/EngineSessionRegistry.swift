import Foundation

/// Actor-owned reservations prevent a late readiness reply from resurrecting
/// a cancelled launch or replacing a newer engine for the same disk.
public struct EngineSessionRegistry: Sendable {
    public enum Phase: Sendable { case preparing, running, stopping }
    public struct Ticket: Equatable, Sendable {
        public let identity: String
        private let generation: UUID
        fileprivate init(identity: String) { self.identity = identity; generation = UUID() }
    }
    private struct Entry: Sendable { let ticket: Ticket; var phase: Phase }
    private var entries: [String: Entry] = [:]
    public init() {}

    public mutating func reserve(_ identity: String) throws -> Ticket {
        guard !identity.isEmpty, identity.utf8.count <= 100 else { throw MountFailure.invalidRequest }
        guard entries[identity] == nil else { throw MountFailure.busy }
        let ticket = Ticket(identity: identity)
        entries[identity] = Entry(ticket: ticket, phase: .preparing)
        return ticket
    }
    public func phase(_ ticket: Ticket) -> Phase? {
        guard entries[ticket.identity]?.ticket == ticket else { return nil }
        return entries[ticket.identity]?.phase
    }
    public mutating func activate(_ ticket: Ticket) throws {
        guard phase(ticket) == .preparing else { throw MountFailure.cancelled }
        entries[ticket.identity]?.phase = .running
    }
    public mutating func cancelPreparation(_ identity: String) {
        guard entries[identity]?.phase == .preparing else { return }
        entries.removeValue(forKey: identity)
    }
    public mutating func beginStop(_ ticket: Ticket) -> Bool {
        guard phase(ticket) == .running else { return false }
        entries[ticket.identity]?.phase = .stopping
        return true
    }
    public mutating func retryStop(_ ticket: Ticket) {
        guard phase(ticket) == .stopping else { return }
        entries[ticket.identity]?.phase = .running
    }
    public mutating func finish(_ ticket: Ticket) {
        guard entries[ticket.identity]?.ticket == ticket else { return }
        entries.removeValue(forKey: ticket.identity)
    }
}
