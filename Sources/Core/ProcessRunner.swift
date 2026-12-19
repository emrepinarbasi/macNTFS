import Foundation
import Darwin

public enum ProcessRunner {
    public struct Result { public let status: Int32; public let output: Data }

    /// Redirects output to an unlinked temporary file: no pipe-buffer deadlocks or persistent raw logs.
    public static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval = 20) throws -> Result {
        var template = Array("/private/tmp/macntfs-process.XXXXXX".utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        template.withUnsafeBufferPointer { _ = unlink($0.baseAddress!) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let process = Process()
        process.executableURL = executable; process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning {
            process.terminate()
            let grace = Date().addingTimeInterval(2)
            while process.isRunning && Date() < grace { Thread.sleep(forTimeInterval: 0.02) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            throw CocoaError(.userCancelled)
        }
        try output.seek(toOffset: 0)
        let bytes = try output.read(upToCount: 65537) ?? Data()
        guard bytes.count <= 65536 else { throw CocoaError(.fileReadTooLarge) }
        return Result(status: process.terminationStatus, output: bytes)
    }
}
