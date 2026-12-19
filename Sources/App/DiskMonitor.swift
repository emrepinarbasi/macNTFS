import Foundation
import DiskArbitration
import Darwin
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

// All callbacks are scheduled on the main run loop. No mount approval callbacks are registered.
final class DiskMonitor {
    private var session: DASession?
    private var volumes: [String: Volume] = [:]
    var onChange: (([Volume]) -> Void)?
    var onEvent: ((String) -> Void)?
    var onRemoval: ((Volume) -> Void)?
    private(set) var error: String?

    func start() {
        guard session == nil else { return }
        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            error = "Disk Arbitration session unavailable"
            return
        }
        self.session = session
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, diskAppeared, context)
        DARegisterDiskDisappearedCallback(session, nil, diskDisappeared, context)
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, diskChanged, context)
        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    func stop() {
        guard let session else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        DAUnregisterCallback(session, unsafeBitCast(diskAppeared, to: UnsafeMutableRawPointer.self), context)
        DAUnregisterCallback(session, unsafeBitCast(diskDisappeared, to: UnsafeMutableRawPointer.self), context)
        DAUnregisterCallback(session, unsafeBitCast(diskChanged, to: UnsafeMutableRawPointer.self), context)
        DASessionUnscheduleFromRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.session = nil
    }

    deinit { stop() }

    func refresh() {
        guard let session else { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else {
            error = "Disk enumeration unavailable"; return
        }
        error = nil
        let devices = Set(names)
        let partitions = names.filter { $0.hasPrefix("disk") && Volume.isValidPartition($0) }
        for name in Set(volumes.keys).union(partitions) {
            if !devices.contains(name) { removeName(name); continue }
            if let disk = DADiskCreateFromBSDName(nil, session, name) { update(disk) }
        }
        // User-owned FSKit leases can change without physical disk metadata changing.
        publish()
    }

    fileprivate func update(_ disk: DADisk) {
        guard let raw = DADiskGetBSDName(disk) else { return }
        let bsdName = String(cString: raw)
        guard let description = DADiskCopyDescription(disk) as? [String: Any] else { return }
        var kind = description[kDADiskDescriptionVolumeKindKey as String] as? String ?? "unknown"
        let isLeaf = description[kDADiskDescriptionMediaLeafKey as String] as? Bool ?? false
        let isWhole = description[kDADiskDescriptionMediaWholeKey as String] as? Bool ?? false
        // Display recognized volumes and unmounted leaf partitions; never infer NTFS from a GPT type.
        guard !isWhole, isLeaf || kind != "unknown" else { return }
        let path = (description[kDADiskDescriptionVolumePathKey as String] as? URL)?.path
        let internalDevice = description[kDADiskDescriptionDeviceInternalKey as String] as? Bool
        let deviceProtocol = description[kDADiskDescriptionDeviceProtocolKey as String] as? String
        let physical = deviceProtocol.map(Volume.isPhysicalBus) ?? false
        var access: AccessMode = path == nil ? .unmounted : .unknown
        var available: Int64?
        var capacity = (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0
        if let path {
            if let stats = try? MountTable.mounted(at: path) {
                access = stats.readOnly ? .readOnly : .readWrite
                available = stats.available
                if let cached = stats.capacity, cached > 0 { capacity = cached }
            }
        }
        let identity = DiskIdentity.identifier(in: description)
        let registry = try? MediaIdentity.registryID(for: bsdName)
        var name = description[kDADiskDescriptionVolumeNameKey as String] as? String
        if path == nil, let registry, let old = volumes[bsdName], old.mediaRegistryID == registry,
           old.isNTFS, old.identity == identity, kind == "unknown" || Volume.isNTFS(kind) {
            if kind == "unknown" { kind = "ntfs" }
            if name?.isEmpty != false { name = old.name }
        }
        let volume = Volume(
            bsdName: bsdName,
            name: name
                ?? description[kDADiskDescriptionMediaNameKey as String] as? String ?? bsdName,
            fileSystem: kind, mountPath: path, capacity: capacity, available: available,
            isInternal: internalDevice, isPhysical: physical, access: access,
            identity: identity, mediaRegistryID: registry,
            approvalKey: DriveApproval.key(description: description, identity: identity, uid: geteuid())
        )
        if volumes[bsdName] != volume {
            volumes[bsdName] = volume
            onEvent?("volume_updated \(bsdName) filesystem=\(kind) access=\(access.rawValue)")
            publish()
        }
    }

    fileprivate func remove(_ disk: DADisk) {
        guard let raw = DADiskGetBSDName(disk) else { return }
        let name = String(cString: raw)
        if let description = DADiskCopyDescription(disk) as? [String: Any],
           let oldIdentity = DiskIdentity.identifier(in: description),
           let current = volumes[name]?.identity, oldIdentity != current { return }
        removeName(name)
    }
    private func removeName(_ name: String) {
        guard let removed = volumes.removeValue(forKey: name) else { return }
        onRemoval?(removed)
        onEvent?("volume_disappeared \(name)")
        publish()
    }

    private func publish() { onChange?(volumes.values.sorted { $0.bsdName < $1.bsdName }) }
}

private let diskAppeared: DADiskAppearedCallback = { disk, context in
    guard let context else { return }
    Unmanaged<DiskMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
}
private let diskChanged: DADiskDescriptionChangedCallback = { disk, _, context in
    guard let context else { return }
    Unmanaged<DiskMonitor>.fromOpaque(context).takeUnretainedValue().update(disk)
}
private let diskDisappeared: DADiskDisappearedCallback = { disk, context in
    guard let context else { return }
    Unmanaged<DiskMonitor>.fromOpaque(context).takeUnretainedValue().remove(disk)
}
