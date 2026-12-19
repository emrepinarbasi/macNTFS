import Foundation
import CryptoKit

/// Stages a vendor-signed installer. Only the macOS Installer app can install it.
/// This code runs in the desktop process, never in the privileged helper.
public enum MacFUSEInstaller {
    public enum Failure: Error { case download, verification, image, package }
    public static let release = URL(string: "https://github.com/macfuse/macfuse/releases/tag/macfuse-5.5.0")!
    public static let download = URL(string: "https://github.com/macfuse/macfuse/releases/download/macfuse-5.5.0/macfuse-5.5.0.dmg")!
    static let imageDigest = "92c21ef2db4199bcf5bddc8e6efb57b23ecb9715f74ab38cba2c77ab226d3830"
    static let packageDigest = "5acf9e30bab227707de8d15eb28472a0cc9ed45709846b3e067d283294dc7f9e"

    static func check(_ file: URL, size: Int, digest: String) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false, values.fileSize == size else {
            throw Failure.verification
        }
        let hash = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        guard hash == digest else { throw Failure.verification }
    }

    @discardableResult
    private static func run(_ executable: String, _ args: [String], failure: Failure) throws -> String {
        let proc = Process(), output = Pipe()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LANG":"C"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        try output.fileHandleForWriting.close()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw failure }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static var embeddedImage: URL? {
        Bundle.main.url(forResource:"macfuse-5.5.0", withExtension:"dmg", subdirectory:"Components")
    }

    // No fallback to a different build or to a package found on another volume.
    public static func prepare() async throws -> URL {
        guard let file = embeddedImage else { throw Failure.image }
        return try stage(file)
    }

    // An isolated, read-only disk image. Never discover installers by searching /Volumes.
    static func stage(_ input: URL) throws -> URL {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("MacNTFS-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let image = directory.appendingPathComponent("macfuse-5.5.0.dmg")
        let point = directory.appendingPathComponent("Image", isDirectory: true)
        let package = directory.appendingPathComponent("Install macFUSE.pkg")
        var attached = false, complete = false
        defer {
            // Never delete a mount point recursively, even if detach failed.
            if attached {
                _ = try? run("/usr/bin/hdiutil", ["detach",point.path], failure: .image)
            }
            if !complete { try? fm.removeItem(at: package) }
            try? fm.removeItem(at: image)
            _ = rmdir(point.path)
            _ = rmdir(directory.path)
        }
        try fm.copyItem(at: input, to: image)
        try check(image, size: 22_946_514, digest: imageDigest)
        try run("/usr/bin/codesign", ["--verify","--strict",
            "-R=anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\" and identifier \"macfuse-5\"",
            image.path], failure: .verification)
        try fm.createDirectory(at: point, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach","-readonly","-nobrowse","-noautoopen","-mountpoint",point.path,image.path], failure: .image)
        attached = true
        try fm.copyItem(at: point.appendingPathComponent(package.lastPathComponent), to: package)
        try check(package, size: 21_572_866, digest: packageDigest)
        let signature = try run("/usr/sbin/pkgutil", ["--check-signature",package.path], failure: .package)
        guard signature.contains("Developer ID Installer: Benjamin Fleischer (3T5GSNBU6W)") else { throw Failure.package }
        try run("/usr/bin/hdiutil", ["detach",point.path], failure: .image)
        attached = false
        complete = true
        return package
    }
}
