import Foundation
import Darwin

/// A PID alone is reusable. This stamp is used only to observe the previously
/// verified engine's exit; it never authorizes sending a signal to that PID.
public struct ProcessIdentity: Equatable, Sendable {
    public let pid: Int32
    public let uid: UInt32
    public let parentPID: UInt32
    public let seconds: UInt64
    public let microseconds: UInt64
    public static func capture(_ pid: Int32) throws -> ProcessIdentity {
        var info = proc_bsdinfo()
        let count = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard pid > 0, count == MemoryLayout<proc_bsdinfo>.size else { throw MountFailure.backendUnavailable }
        return ProcessIdentity(pid: pid, uid: info.pbi_uid, parentPID: info.pbi_ppid,
                               seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }
    public func hasExited() throws -> Bool {
        var info = proc_bsdinfo()
        errno = 0
        let count = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if count == 0 && errno == ESRCH { return true }
        guard count == MemoryLayout<proc_bsdinfo>.size else { throw MountFailure.backendUnavailable }
        if info.pbi_start_tvsec != seconds || info.pbi_start_tvusec != microseconds { return true }
        // A zombie has closed its descriptors and cannot write to the device.
        return info.pbi_status == SZOMB
    }
}
