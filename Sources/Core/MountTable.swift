import Foundation
import Darwin

public struct MountedFileSystem: Sendable {
    public let point: String
    public let source: String
    public let kind: String
    public let readOnly: Bool
    public let capacity: Int64?
    public let available: Int64?
}

public enum MountTable {
    /// Read only cached kernel records. Never ask an unresponsive FUSE volume
    /// for fresh statistics on the UI or privileged coordinator's executor.
    public static func read() throws -> [MountedFileSystem] {
        for _ in 0..<3 {
            let count = getfsstat(nil, 0, MNT_NOWAIT)
            guard count > 0, count < 4096 else { throw MountFailure.systemError }
            let capacity = Int(count) + 8
            var records = Array<statfs>(repeating: statfs(), count: capacity)
            let copied = records.withUnsafeMutableBufferPointer {
                getfsstat($0.baseAddress, Int32($0.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
            }
            guard copied > 0 else { throw MountFailure.systemError }
            // A full buffer might hide another mount. Retry rather than turn
            // a truncated snapshot into false proof of an unmounted engine.
            if copied >= capacity { continue }
            return records.prefix(Int(copied)).map { original in
                var record = original
                func string<T>(_ value: inout T) -> String {
                    withUnsafePointer(to: &value) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
                }
                func bytes(_ blocks: UInt64) -> Int64? {
                    guard record.f_bsize > 0 else { return nil }
                    let (size, overflow) = blocks.multipliedReportingOverflow(by: UInt64(record.f_bsize))
                    guard !overflow, size <= Int64.max else { return nil }
                    return Int64(size)
                }
                return MountedFileSystem(point: string(&record.f_mntonname), source: string(&record.f_mntfromname),
                    kind: string(&record.f_fstypename), readOnly: record.f_flags & UInt32(MNT_RDONLY) != 0,
                    capacity: bytes(record.f_blocks), available: bytes(record.f_bavail))
            }
        }
        throw MountFailure.systemError
    }
    public static func mounted(at point: String) throws -> MountedFileSystem? {
        let matches = try read().filter { $0.point == point }
        guard matches.count <= 1 else { throw MountFailure.verificationFailed }
        return matches.first
    }
}
