import Foundation
import Darwin

/// Runs in the desktop user's bootstrap session. Only the selected capability
/// and /dev/null are inherited; no administrative process or shell is started.
public final class UserEngineProcess: @unchecked Sendable {
    public let pid: pid_t
    private let lock = NSLock()
    private var finished = false
    private var status: Int32?

    public init(executable: URL, descriptor: Int32, arguments: [String], environment: [String: String]) throws {
        guard geteuid() >= 501, getuid() == geteuid(), getgid() == getegid(),
              descriptor >= 3, fcntl(descriptor, F_GETFD) >= 0 else { throw MountFailure.unsafeDevice }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw MountFailure.systemError }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw MountFailure.systemError }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0 else { throw MountFailure.systemError }
        for fd: Int32 in 0...2 {
            guard posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) == 0 else {
                throw MountFailure.systemError
            }
        }
        let result = descriptor == 3
            ? posix_spawn_file_actions_addinherit_np(&actions, descriptor)
            : posix_spawn_file_actions_adddup2(&actions, descriptor, 3)
        guard result == 0 else { throw MountFailure.systemError }
        var argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        var env = environment.sorted(by: { $0.key < $1.key }).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + env { free(pointer) } }
        var child: pid_t = 0
        guard posix_spawn(&child, executable.path, &actions, &attributes, &argv, &env) == 0 else { throw MountFailure.systemError }
        pid = child
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        if finished { return false }
        var code: Int32 = 0
        let result = waitpid(pid, &code, WNOHANG)
        if result == pid { finished = true; status = code; return false }
        if result < 0 && errno == ECHILD { finished = true; return false }
        return true
    }

    public var exitStatus: Int32? {
        _ = isRunning
        lock.lock(); defer { lock.unlock() }
        return status
    }

    /// Caller must independently verify that the filesystem is unmounted.
    public func terminateUnmounted() {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return }
        // An unreaped child PID cannot be reused by an unrelated process.
        _ = kill(pid, SIGTERM)
    }
}
