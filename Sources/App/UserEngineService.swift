import Foundation
import Darwin
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

final class UserEngineService: NSObject, UserEngineProtocol {
    private let controller = UserEngineController()
    func snapshots() async -> [OwnedMountSnapshot] { await controller.snapshots() }
    func launch(_ request: Data, device: FileHandle, mountPoint: String, reply: @escaping (Data) -> Void) {
        Task { reply(await controller.launch(request, device: device, point: mountPoint)) }
    }
    func running(_ identity: String, reply: @escaping (Data) -> Void) {
        Task { reply(await controller.running(identity)) }
    }
    func stopUnmounted(_ identity: String, reply: @escaping (Data) -> Void) {
        Task { reply(await controller.stop(identity)) }
    }
}

private actor UserEngineController {
    private struct Child {
        let process: UserEngineProcess
        let point: String
        let request: MountRequest
        let ticket: EngineSessionRegistry.Ticket
    }
    private var children: [String: Child] = [:]
    private var sessions = EngineSessionRegistry()
    private func encode(_ running: Bool, _ succeeded: Bool, pid: Int32? = nil) -> Data {
        (try? JSONEncoder().encode(UserEngineReply(running: running, succeeded: succeeded, pid: pid))) ?? Data()
    }
    func launch(_ data: Data, device: FileHandle, point: String) async -> Data {
        defer { try? device.close() }
        do {
            guard #available(macOS 15.4, *), geteuid() >= 501, HelperConnection.ownTeam() != nil,
                  SetupActions.installed,
                  data.count <= 2048, let request = try? JSONDecoder().decode(MountRequest.self, from: data),
                  Volume.isValidPartition(request.bsdName), !request.identity.isEmpty, request.identity.utf8.count <= 100,
                  let mediaID = request.mediaRegistryID,
                  try MediaIdentity.registryID(for: request.bsdName) == mediaID,
                  children[request.identity] == nil,
                  point.hasPrefix("/Volumes/MacNTFS/"),
                  URL(fileURLWithPath: point).deletingLastPathComponent().path == "/Volumes/MacNTFS",
                  let executable = Bundle.main.url(forResource: "ntfs-3g", withExtension: nil, subdirectory: "Engine")
            else { return encode(false, false) }
            let ticket = try sessions.reserve(request.identity)
            var launched = false
            defer { if !launched { sessions.finish(ticket) } }
            guard let backend = MacFUSEBackend.current, try await backend.availableToUser(),
                  sessions.phase(ticket) == .preparing, children[request.identity] == nil else { return encode(false, false) }
            var raw = stat(), named = stat(), directory = stat(), parent = stat()
            let fd = device.fileDescriptor
            guard fd >= 3, fstat(fd, &raw) == 0, stat("/dev/" + request.bsdName, &named) == 0,
                  raw.st_mode & S_IFMT == S_IFBLK, raw.st_dev == named.st_dev,
                  raw.st_ino == named.st_ino, raw.st_rdev == named.st_rdev,
                  fcntl(fd, F_GETFL) & O_ACCMODE == O_RDWR,
                  lstat(point, &directory) == 0, directory.st_mode & S_IFMT == S_IFDIR,
                  directory.st_uid == geteuid(), directory.st_mode & 0o077 == 0,
                  lstat("/Volumes/MacNTFS", &parent) == 0, parent.st_uid == 0,
                  parent.st_mode & S_IFMT == S_IFDIR, parent.st_mode & 0o022 == 0
            else { return encode(false, false) }
            try sessions.activate(ticket)
            guard try MediaIdentity.registryID(for: request.bsdName) == mediaID else { return encode(false, false) }
            let process = try UserEngineProcess(executable: executable, descriptor: fd,
                arguments: ["/dev/" + request.bsdName, point, "-o",
                    backend.options(uid: geteuid(), gid: getegid())],
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "MACNTFS_DEVICE_FD": "3"])
            children[request.identity] = Child(process: process, point: point, request: request, ticket: ticket)
            launched = true
            return encode(process.isRunning, true, pid: process.pid)
        } catch { return encode(false, false) }
    }
    func running(_ identity: String) -> Data {
        guard identity.utf8.count <= 100, let child = children[identity] else { return encode(false, true) }
        return encode(child.process.isRunning, true)
    }
    func snapshots() -> [OwnedMountSnapshot] {
        children.values.compactMap { child in
            guard child.process.isRunning, let state = try? MountTable.mounted(at: child.point), state.kind == "macfuse" else { return nil }
            let source = state.source
            guard MacFUSEBackend.current?.accepts(source: source, partition: child.request.bsdName) == true else { return nil }
            return OwnedMountSnapshot(request: child.request, path: child.point, sourceBSD: String(source.dropFirst(5)),
                                      readOnly: state.readOnly)
        }
    }
    func stop(_ identity: String) async -> Data {
        guard identity.utf8.count <= 100 else { return encode(false, false) }
        guard let child = children[identity] else {
            sessions.cancelPreparation(identity)
            return encode(false, true)
        }
        guard sessions.beginStop(child.ticket) else { return encode(child.process.isRunning, false) }
        var stopped = false
        defer { if !stopped { sessions.retryStop(child.ticket) } }
        // The root broker must unmount first; inability to inspect is a refusal.
        do { guard try MountTable.mounted(at: child.point) == nil else { return encode(child.process.isRunning, false) } }
        catch { return encode(child.process.isRunning, false) }
        child.process.terminateUnmounted()
        let deadline = Date().addingTimeInterval(5)
        while child.process.isRunning && Date() < deadline {
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return encode(child.process.isRunning, false) }
        }
        guard !child.process.isRunning else { return encode(true, false) }
        do { guard try MountTable.mounted(at: child.point) == nil else { return encode(false, false) } }
        catch { return encode(false, false) }
        guard children[identity]?.ticket == child.ticket else { return encode(false, false) }
        children.removeValue(forKey: identity)
        sessions.finish(child.ticket); stopped = true
        return encode(false, true)
    }
}
