import Foundation
import DiskArbitration
import IOKit
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

enum EjectError: LocalizedError {
    case refused, staleDevice, system(String)
    var errorDescription: String? {
        switch self {
        case .refused: return "Ejection requires a verified external physical partition."
        case .staleDevice: return "The disk identity changed. Refresh and try again."
        case .system(let message): return message
        }
    }
}

/// Invoked only by a user action. No force option or engine termination is used.
@MainActor final class DiskEjector: EjectBackend {
    private let session: DASession
    private let disk: DADisk
    private let wholeDisk: DADisk
    private let bsd: String
    private init(volume: Volume) throws {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, volume.bsdName),
              let whole = DADiskCopyWholeDisk(disk) else { throw EjectError.staleDevice }
        self.session = session; self.disk = disk; wholeDisk = whole; bsd = volume.bsdName
        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }
    deinit { DASessionUnscheduleFromRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) }

    static func eject(_ volume: Volume) async throws {
        do {
            let operation = try DiskEjector(volume: volume)
            try await EjectCoordinator.run(volume, backend: operation)
        } catch MountFailure.identityChanged { throw EjectError.staleDevice }
        catch MountFailure.unsafeDevice { throw EjectError.refused }
    }
    func snapshot() async throws -> EjectSnapshot {
        guard let details = DADiskCopyDescription(disk) as? [String: Any],
              let wholeDetails = DADiskCopyDescription(wholeDisk) as? [String: Any],
              let identity = DiskIdentity.identifier(in: details) else { throw EjectError.staleDevice }
        let media = DADiskCopyIOMedia(wholeDisk)
        guard media != 0 else { throw EjectError.staleDevice }
        defer { IOObjectRelease(media) }
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &registryID) == KERN_SUCCESS else { throw EjectError.staleDevice }
        let transport = wholeDetails[kDADiskDescriptionDeviceProtocolKey as String] as? String ?? ""
        let physical = ["USB", "FireWire", "Thunderbolt", "SATA", "PCI-Express", "Secure Digital"].contains(transport)
        return EjectSnapshot(identity: identity, wholeRegistryID: registryID,
            externalPhysical: physical && details[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false
                && wholeDetails[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
            mediaRegistryID: try MediaIdentity.registryID(for: bsd))
    }
    func unmountWholeNormally() async throws { try await perform(eject: false) }
    func ejectWhole() async throws { try await perform(eject: true) }
    private func perform(eject: Bool) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let reply = EjectReply(continuation, owner: self)
            let context = Unmanaged.passRetained(reply).toOpaque()
            if eject { DADiskEject(wholeDisk, DADiskEjectOptions(kDADiskEjectOptionDefault), ejectReply, context) }
            else { DADiskUnmount(wholeDisk, DADiskUnmountOptions(kDADiskUnmountOptionWhole), ejectReply, context) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak reply] in
                reply?.finish(EjectError.system("The disk operation timed out. Refresh its state before retrying."))
            }
        }
    }
}

// The C callback keeps its context and DASession alive even after a timeout.
// A late unmount callback only finishes this reply; it never initiates eject.
private final class EjectReply: @unchecked Sendable {
    private let lock = NSLock()
    private let owner: DiskEjector
    private var continuation: CheckedContinuation<Void, Error>?
    init(_ continuation: CheckedContinuation<Void, Error>, owner: DiskEjector) {
        self.continuation = continuation; self.owner = owner
    }
    func finish(_ error: Error?) {
        lock.lock(); let value = continuation; continuation = nil; lock.unlock()
        if let error { value?.resume(throwing: error) } else { value?.resume() }
    }
}
private let ejectReply: DADiskUnmountCallback = { _, dissenter, context in
    guard let context else { return }
    let error: Error? = dissenter.map {
        EjectError.system("\(DADissenterGetStatusString($0) as String? ?? "Disk is busy or ejection was denied.") (\(DADissenterGetStatus($0)))")
    }
    Unmanaged<EjectReply>.fromOpaque(context).takeRetainedValue().finish(error)
}
