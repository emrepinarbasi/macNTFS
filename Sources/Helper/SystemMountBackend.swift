import Foundation
import Security
import CryptoKit
import Darwin
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

actor SystemMountBackend: MountBackend {
    private let disks: DiskAccess
    private let app: URL
    private let engine: URL
    private var user: uid_t?
    private var pendingEngine: UserEnginePeer?
    private var activeOwner: UUID?
    private var scopedApproval: String?
    private var maintenance = false
    private var disconnectedOwners: Set<UUID> = []
    private struct OwnedEngine {
        let peer: UserEnginePeer
        let point: String
        let uid: uid_t
        let owner: UUID
        let request: MountRequest
        var processIdentity: ProcessIdentity?
    }
    private var processes: [String: OwnedEngine] = [:]

    init() throws {
        disks = try DiskAccess()
        guard let path = WriteSetup.helperBundlePath(), path == WriteSetup.installedPath else {
            throw MountFailure.backendUnavailable
        }
        app = URL(fileURLWithPath: path, isDirectory: true)
        engine = app.appendingPathComponent("Contents/Resources/Engine", isDirectory: true)
    }
    func acceptUser(_ uid: uid_t, owner: UUID, engine: UserEnginePeer) -> Bool {
        guard user == nil, !maintenance, !disconnectedOwners.contains(owner) else { return false }
        user = uid; activeOwner = owner; pendingEngine = engine
        return true
    }
    func endUser() async {
        let owner = activeOwner
        user = nil; activeOwner = nil; pendingEngine = nil; scopedApproval = nil
        if let owner, disconnectedOwners.contains(owner) { await reapUnmounted() }
    }
    func clientDisconnected(_ owner: UUID) async {
        guard activeOwner == owner || processes.values.contains(where: { $0.owner == owner }) else { return }
        disconnectedOwners.insert(owner)
        await reapUnmounted()
    }

    func readiness() async throws { try await preflight(nil) }
    func readiness(for request: MountRequest) async throws { try await preflight(request) }

    private func preflight(_ request: MountRequest?) async throws {
        guard #available(macOS 15.4, *), geteuid() == 0, let team = HelperConnection.ownTeam(),
              app.path == WriteSetup.installedPath else { throw MountFailure.backendUnavailable }
        // Privileged execution requires an immutable installation; drag-and-drop user-owned bundles fail closed.
        try rootOwned(app)
        try rootOwned(app.appendingPathComponent("Contents/Resources/Engine/ntfs-3g"))
        try rootOwned(app.appendingPathComponent("Contents/Resources/Engine/macntfs-health"))
        try trustedCode(app, requirement: HelperConnection.requirement(identifier: HelperConnection.appIdentifier, team: team))
        for (name, id) in [("ntfs-3g", "org.macntfs.engine"), ("macntfs-health", "org.macntfs.health")] {
            try trustedCode(engine.appendingPathComponent(name),
                            requirement: HelperConnection.requirement(identifier: id, team: team))
        }
        let fuse = URL(fileURLWithPath: "/Library/Filesystems/macfuse.fs")
        try rootOwned(fuse.appendingPathComponent("Contents/Info.plist"))
        let fuseInfo = NSDictionary(contentsOf: fuse.appendingPathComponent("Contents/Info.plist"))
        guard let version = fuseInfo?["CFBundleShortVersionString"] as? String, version == MacFUSEBackend.requiredVersion,
              let backend = MacFUSEBackend.current else {
            throw MountFailure.backendUnavailable
        }
        let records = try JSONDecoder().decode(EngineValidations.self, from: Data(contentsOf: engine.appendingPathComponent("validation.json")))
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let validated = records.supports(osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, arch: architecture, fuse: version, selected: backend)
        // FSKit module availability is checked in the desktop session. For VFS
        // require both an active driver and the signed, root-owned installation.
        if backend == .vfs {
            let extensions = fuse.appendingPathComponent("Contents/Extensions")
            // macFUSE 5.5.0 installs Extensions/15 as a symlink to 14.
            let bundle = extensions.appendingPathComponent("15/macfuse.kext").resolvingSymlinksInPath()
            guard MacFUSEBackend.loadedVFSVersion == version,
                  bundle.path.hasPrefix(extensions.path + "/") else { throw MountFailure.backendUnavailable }
            try rootOwned(bundle)
            try trustedCode(bundle, requirement: "anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\" " +
                            "and identifier \"io.macfuse.filesystems.macfuse.23\" and info[CFBundleVersion] = \"\(version)\"")
        }
        // Runtime is installed independently. Never follow a user-writable /usr/local/lib replacement.
        let runtime = URL(fileURLWithPath: "/usr/local/lib/libfuse.2.dylib").resolvingSymlinksInPath()
        guard RuntimeLocation.allowed(runtime) else { throw MountFailure.backendUnavailable }
        try rootOwned(runtime)
        try trustedCode(runtime, requirement: "anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\"")
        guard let request else {
            guard validated else { throw MountFailure.validationRequired }
            return
        }
        // An external boot disk must never be a handover target, even on USB.
        let info = try ProcessRunner.run(URL(fileURLWithPath: "/usr/sbin/diskutil"), ["info","-plist","/"])
        guard info.status == 0, let root = try PropertyListSerialization.propertyList(from:info.output,format:nil) as? [String:Any],
              let stores = root["APFSPhysicalStores"] as? [[String:Any]],
              DriveApproval.excludesStartupDisk(request.bsdName, stores:stores.map { $0["APFSPhysicalStore"] as? String ?? "" })
        else { throw MountFailure.unsafeDevice }
        if !validated {
            guard let uid = user else { throw MountFailure.validationRequired }
            let key = try disks.approvalKey(request, uid:uid)
            guard DriveApproval.granted(key, uid:uid) else { throw MountFailure.validationRequired }
            if let prior = scopedApproval {
                guard prior == key else { throw MountFailure.identityChanged }
            } else {
                let target = try disks.inspect(request)
                guard target.canEject, target.fileSystem.lowercased() == "ntfs",
                      target.access == .readOnly, let path = target.mountPath,
                      let state = try MountTable.mounted(at: path), state.readOnly,
                      state.kind == "ntfs", state.source == "/dev/" + request.bsdName else { throw MountFailure.unsafeDevice }
                scopedApproval = key
            }
        }
    }

    func inspect(_ request: MountRequest) async throws -> Volume {
        let physical = try disks.inspect(request)
        guard let owned = processes[request.identity], owned.request == request, let state = try? mountState(owned.point, request),
              state.point == owned.point, state.kind == "macfuse" else { return physical }
        return Volume(bsdName: physical.bsdName, name: physical.name, fileSystem: "ntfs-3g",
                      mountPath: owned.point, capacity: physical.capacity, available: physical.available,
                      isInternal: physical.isInternal, isPhysical: physical.isPhysical,
                      access: state.readOnly ? .readOnly : .readWrite, identity: physical.identity, mediaRegistryID: physical.mediaRegistryID)
    }
    func health(_ request: MountRequest) async throws -> NTFSHealth {
        _ = try disks.disk(request)
        let result = try ProcessRunner.run(engine.appendingPathComponent("macntfs-health"), ["/dev/" + request.bsdName])
        guard result.status == 0 || result.status == 2 else { throw MountFailure.healthUnknown }
        let report = try EngineHealthReport.decode(result.output, expectedVersion: "2026.9.28")
        guard (result.status == 0) == (report.health == .clean) else { throw MountFailure.healthUnknown }
        return report.health
    }
    func claim(_ request: MountRequest) async throws { try await disks.claim(request) }
    func release(_ request: MountRequest) async { disks.release(request) }
    func unmount(_ request: MountRequest) async throws { try await disks.unmount(request) }

    private func newMountPoint(_ request: MountRequest) -> String {
        let hash = SHA256.hash(data: Data(request.identity.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "/Volumes/MacNTFS/" + hash + "-" + UUID().uuidString
    }

    func mount(_ request: MountRequest) async throws {
        try await readiness(for: request)
        let volume = try disks.inspect(request)
        guard volume.mountPath == nil, volume.access == .unmounted, let user, let peer = pendingEngine, let owner = activeOwner,
              processes[request.identity] == nil,
              let account = getpwuid(user) else { throw MountFailure.stillMounted }
        let gid = account.pointee.pw_gid
        if mkdir("/Volumes/MacNTFS", 0o755) != 0 && errno != EEXIST { throw MountFailure.systemError }
        try rootOwned(URL(fileURLWithPath: "/Volumes/MacNTFS"))
        let point = newMountPoint(request)
        guard mkdir(point, 0o700) == 0 else { throw MountFailure.systemError }
        processes[request.identity] = OwnedEngine(peer: peer, point: point, uid: user, owner: owner, request: request)
        guard chown(point, user, gid) == 0 else { throw MountFailure.systemError }
        _ = try disks.disk(request)
        let descriptor = open("/dev/" + request.bsdName, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw MountFailure.unsafeDevice }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var opened = stat(), named = stat()
        guard fstat(descriptor, &opened) == 0, stat("/dev/" + request.bsdName, &named) == 0,
              opened.st_mode & S_IFMT == S_IFBLK, opened.st_rdev == named.st_rdev,
              opened.st_dev == named.st_dev, opened.st_ino == named.st_ino else { throw MountFailure.identityChanged }
        _ = try disks.disk(request)
        let result = try await peer.launch(request, descriptor: handle, point: point)
        guard result.succeeded, result.running else { throw MountFailure.backendUnavailable }
        guard let pid = result.pid, let team = HelperConnection.ownTeam() else { throw MountFailure.backendUnavailable }
        let stamp = try ProcessIdentity.capture(pid)
        let caller = peer.clientPID
        guard caller > 0, stamp.uid == user, stamp.parentPID == UInt32(caller) else { throw MountFailure.backendUnavailable }
        try trustedEngineProcess(pid, team: team)
        guard try ProcessIdentity.capture(pid) == stamp, processes[request.identity]?.point == point else { throw MountFailure.identityChanged }
        processes[request.identity]?.processIdentity = stamp
    }

    func verify(_ request: MountRequest) async throws -> Bool {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            guard let backend = MacFUSEBackend.current, let owned = processes[request.identity],
                  owned.request == request, try await owned.peer.running(request.identity).running else { return false }
            let point = owned.point
            if let mounted = try MountTable.mounted(at: point) {
                let source = mounted.source
                guard mounted.kind == "macfuse", !mounted.readOnly,
                      backend.accepts(source: source, partition: request.bsdName) else { return false }
                let info = try ProcessRunner.run(URL(fileURLWithPath: "/usr/sbin/diskutil"), ["info", "-plist", source])
                guard info.status == 0,
                      let disk = try PropertyListSerialization.propertyList(from: info.output, format: nil) as? [String: Any]
                else { return false }
                // Disk Arbitration can lag behind the kernel's mount table.
                if let path = disk["MountPoint"] as? String, !path.isEmpty {
                    guard backend.verifies(disk, source: source, partition: request.bsdName, point: point),
                          let live = try MountTable.mounted(at: point), live.kind == "macfuse",
                          live.source == source, !live.readOnly else { return false }
                    _ = try disks.disk(request)
                    return true
                }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    func stopOwnedEngine(_ request: MountRequest) async throws {
        // Do not terminate a FUSE daemon while its filesystem is still mounted.
        if let owned = processes[request.identity] {
            guard owned.request == request else { throw MountFailure.identityChanged }
            let point = owned.point
            let backend = OwnedStopAdapter(inspect: { [self] in
                guard let state = try? await mountState(point, request) else { return .unknown }
                if state.point != point { return .absent }
                return state.kind == "macfuse" ? .owned : .foreign
            }, unmount: {
                let result = try ProcessRunner.run(URL(fileURLWithPath: "/sbin/umount"), [point])
                guard result.status == 0 else { throw MountFailure.rollbackFailed }
            }, stop: {
                if let result = try? await owned.peer.stop(request.identity), result.succeeded, !result.running { return true }
                // If the client disappeared, a normal unmount can still let
                // the child exit. Observe only the independently verified
                // PID/start-time stamp; never kill or adopt another process.
                guard let stamp = owned.processIdentity else { return false }
                for _ in 0..<50 {
                    if (try? stamp.hasExited()) == true { return true }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                return false
            })
            try await OwnedEngineTeardown.stop(backend)
            guard processes[request.identity]?.point == point else { throw MountFailure.identityChanged }
            processes.removeValue(forKey: request.identity)
            _ = rmdir(point)
        }
    }

    func unmountOwned(_ request: MountRequest, uid: uid_t) async throws {
        guard user == nil, !maintenance else { throw MountFailure.busy }
        _ = try disks.disk(request)
        let requests = try OwnedEjectPlan.select(request, leases: processes.values.map {
            OwnedEjectLease(request: $0.request, uid: $0.uid)
        }, uid: uid)
        user = uid
        defer { user = nil }
        for sibling in requests {
            try await stopOwnedEngine(sibling)
            disks.release(sibling)
        }
    }

    /// Finder unmounts are observed without terminating mounted engines.
    func reapUnmounted() async {
        guard user == nil, !maintenance else { return }
        maintenance = true
        defer { maintenance = false }
        for (identity, owned) in processes {
            let absent = (try? mountState(owned.point, owned.request))?.point != owned.point
            let removed = (try? disks.disk(owned.request)) == nil
            guard absent || removed || disconnectedOwners.contains(owned.owner) else { continue }
            do { try await stopOwnedEngine(owned.request) } catch { continue }
            disks.releaseIdentity(identity)
        }
        disconnectedOwners = disconnectedOwners.filter { owner in processes.values.contains { $0.owner == owner } }
    }

    private func mountState(_ point: String, _ request: MountRequest) throws -> (point: String, kind: String, readOnly: Bool) {
        guard let state = try MountTable.mounted(at: point) else { return ("", "", false) }
        guard MacFUSEBackend.current?.accepts(source: state.source, partition: request.bsdName) == true
        else { return (state.point, "foreign", state.readOnly) }
        return (state.point, state.kind, state.readOnly)
    }

    func restoreReadOnly(_ request: MountRequest) async throws {
        let volume = try disks.inspect(request)
        guard volume.mountPath == nil, volume.access == .unmounted else { throw MountFailure.rollbackFailed }
        guard processes[request.identity] == nil else { throw MountFailure.rollbackFailed }
        // The owned engine has stopped. Allow the explicit Apple RO mount;
        // mount approval continues to reject handover while an engine is alive.
        disks.release(request)
        let result = try ProcessRunner.run(URL(fileURLWithPath: "/usr/sbin/diskutil"),
                                           ["mount", "readOnly", "/dev/" + request.bsdName])
        guard result.status == 0, try disks.inspect(request).access == .readOnly else { throw MountFailure.rollbackFailed }
    }

    private func rootOwned(_ url: URL) throws {
        var current = url.standardizedFileURL
        while current.path != "/" {
            var stat = stat()
            guard lstat(current.path, &stat) == 0, stat.st_uid == 0,
                  stat.st_mode & S_IFMT != S_IFLNK, stat.st_mode & 0o022 == 0 else { throw MountFailure.backendUnavailable }
            current.deleteLastPathComponent()
        }
    }

    private func trustedCode(_ url: URL, requirement string: String) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              SecRequirementCreateWithString(string as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), requirement) == errSecSuccess else {
            throw MountFailure.backendUnavailable
        }
    }

    private func trustedEngineProcess(_ pid: Int32, team: String) throws {
        var code: SecCode?
        var requirement: SecRequirement?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              SecRequirementCreateWithString(HelperConnection.requirement(identifier: "org.macntfs.engine", team: team) as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw MountFailure.backendUnavailable }
    }
}

private struct OwnedStopAdapter: OwnedEngineTeardownBackend {
    let inspect: @Sendable () async throws -> OwnedMountState
    let unmount: @Sendable () async throws -> Void
    let stop: @Sendable () async throws -> Bool
    func state() async throws -> OwnedMountState { try await inspect() }
    func unmountNormally() async throws { try await unmount() }
    func stopUnmountedEngine() async throws -> Bool { try await stop() }
}
