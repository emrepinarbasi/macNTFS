import Foundation
@main struct Check {
    static func main() async throws {
        let file = try MacFUSEInstaller.stage(URL(fileURLWithPath: CommandLine.arguments[1]))
        defer { try? FileManager.default.removeItem(at: file); _ = rmdir(file.deletingLastPathComponent().path) }
        print("Bundled, checked signatures and extracted", file.lastPathComponent)
        let p=Process()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/xcrun")
        p.arguments=["stapler","validate",file.path]
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {exit(1)}
    }
}
