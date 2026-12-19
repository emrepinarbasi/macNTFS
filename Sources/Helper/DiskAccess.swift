import Foundation
import DiskArbitration
import Darwin
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

final class DiskAccess: @unchecked Sendable {
    let session: DASession
    private let lock = NSLock()
    private var claims: [String: DADisk] = [:]
    private var ledger = ClaimLedger()
    init() throws {
        guard let session = DASessionCreate(nil) else { throw MountFailure.backendUnavailable }
        self.session = session
        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        DARegisterDiskMountApprovalCallback(session, nil, mountApproval, Unmanaged.passUnretained(self).toOpaque())
        DARegisterDiskEjectApprovalCallback(session, nil, ejectApproval, Unmanaged.passUnretained(self).toOpaque())
    }
    deinit {
        DAUnregisterCallback(session, unsafeBitCast(mountApproval, to: UnsafeMutableRawPointer.self), Unmanaged.passUnretained(self).toOpaque())
        DAUnregisterCallback(session, unsafeBitCast(ejectApproval, to: UnsafeMutableRawPointer.self), Unmanaged.passUnretained(self).toOpaque())
        DASessionUnscheduleFromRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }
    fileprivate func owns(_ disk: DADisk) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return claims.values.contains { CFEqual($0, disk) }
    }
    fileprivate func blocksEject(_ disk: DADisk) -> Bool {
        guard let raw = DADiskGetBSDName(disk) else { return owns(disk) }
        lock.lock(); defer { lock.unlock() }
        return ledger.blocksEject(of: String(cString: raw))
    }
    private func remember(_ disk: DADisk, request: MountRequest) throws {
        lock.lock(); defer { lock.unlock() }
        try ledger.reserve(request)
        claims[request.identity] = disk
    }

    func disk(_ request: MountRequest) throws -> DADisk {
        guard Volume.isValidPartition(request.bsdName),
              let disk = DADiskCreateFromBSDName(nil, session, request.bsdName),
              let d = DADiskCopyDescription(disk) as? [String: Any],
              DiskIdentity.identifier(in: d) == request.identity,
              let registryID = request.mediaRegistryID,
              try MediaIdentity.registryID(for: request.bsdName) == registryID else { throw MountFailure.identityChanged }
        return disk
    }

    func approvalKey(_ request: MountRequest, uid: uid_t) throws -> String {
        guard let description = DADiskCopyDescription(try disk(request)) as? [String:Any],
              let key = DriveApproval.key(description:description, identity:DiskIdentity.identifier(in:description), uid:uid)
        else { throw MountFailure.validationRequired }
        return key
    }

    func inspect(_ request: MountRequest) throws -> Volume {
        let disk = try disk(request)
        guard let d = DADiskCopyDescription(disk) as? [String: Any] else { throw MountFailure.identityChanged }
        let path = (d[kDADiskDescriptionVolumePathKey as String] as? URL)?.path
        var kind = d[kDADiskDescriptionVolumeKindKey as String] as? String ?? "unknown"
        var mode: AccessMode = path == nil ? .unmounted : .unknown
        if let path {
            if let stats = try? MountTable.mounted(at: path) {
                mode = stats.readOnly ? .readOnly : .readWrite
                // Handover must identify the actual mounted driver, not only the on-disk format.
                kind = stats.kind
            }
        }
        let deviceProtocol = d[kDADiskDescriptionDeviceProtocolKey as String] as? String ?? ""
        return Volume(bsdName: request.bsdName, name: request.bsdName,
                      fileSystem: kind,
                      mountPath: path, capacity: 0, available: nil,
                      isInternal: d[kDADiskDescriptionDeviceInternalKey as String] as? Bool,
                      isPhysical: Volume.isPhysicalBus(deviceProtocol),
                      access: mode, identity: DiskIdentity.identifier(in: d), mediaRegistryID: request.mediaRegistryID)
    }

    func claim(_ request: MountRequest) async throws {
        let disk = try disk(request)
        try remember(disk, request: request)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let context = Unmanaged.passRetained(DiskReply(continuation)).toOpaque()
                DADiskClaim(disk, 0, { _, _ in Unmanaged.passRetained(DADissenterCreate(nil, DAReturn(kDAReturnBusy), "MacNTFS owns the active filesystem" as CFString)) }, nil, diskReply, context)
            }
        } catch { releaseIdentity(request.identity); throw error }
    }

    func release(_ request: MountRequest) {
        releaseIdentity(request.identity)
    }
    func releaseIdentity(_ identity: String) {
        lock.lock(); let original = claims.removeValue(forKey: identity)
        ledger.release(identity); lock.unlock()
        if let original { DADiskUnclaim(original) }
    }

    func unmount(_ request: MountRequest) async throws {
        let disk = try disk(request)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let context = Unmanaged.passRetained(DiskReply(continuation)).toOpaque()
            DADiskUnmount(disk, 0, diskReply, context)
        }
    }
}

private let mountApproval: DADiskMountApprovalCallback = { disk, context in
    guard let context, Unmanaged<DiskAccess>.fromOpaque(context).takeUnretainedValue().owns(disk) else { return nil }
    return Unmanaged.passRetained(DADissenterCreate(nil, DAReturn(kDAReturnBusy), "MacNTFS owns this partition" as CFString))
}
private let ejectApproval: DADiskEjectApprovalCallback = { disk, context in
    guard let context, Unmanaged<DiskAccess>.fromOpaque(context).takeUnretainedValue().blocksEject(disk) else { return nil }
    return Unmanaged.passRetained(DADissenterCreate(nil, DAReturn(kDAReturnBusy), "Close all MacNTFS mounts before physical ejection" as CFString))
}

private final class DiskReply {
    let continuation: CheckedContinuation<Void, Error>
    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
}
private let diskReply: DADiskUnmountCallback = { _, dissenter, context in
    guard let context else { return }
    let reply = Unmanaged<DiskReply>.fromOpaque(context).takeRetainedValue()
    if dissenter != nil { reply.continuation.resume(throwing: MountFailure.systemError) }
    else { reply.continuation.resume() }
}
