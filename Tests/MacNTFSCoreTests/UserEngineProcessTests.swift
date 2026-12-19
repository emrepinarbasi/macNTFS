import XCTest
import Darwin
@testable import MacNTFSCore

final class UserEngineProcessTests: XCTestCase {
    func testOnlySelectedDescriptorIsInheritedAndEnvironmentIsExplicit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input")
        try Data("capability".utf8).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { try? handle.close() }
        let unrelated = open(input.path, O_RDONLY)
        XCTAssertGreaterThanOrEqual(unrelated, 3)
        defer { close(unrelated) }
        let output = directory.appendingPathComponent("result")
        let code = """
        import os,sys,json
        fd=int(sys.argv[2]); leak=False
        try: os.fstat(fd); leak=True
        except OSError: pass
        data={'content':os.read(3,32).decode(),'leak':leak,'capability':os.environ.get('MACNTFS_DEVICE_FD'),'ambient':os.environ.get('MACNTFS_SECRET_TEST')}
        with open(sys.argv[1],'w') as f:json.dump(data,f)
        """
        setenv("MACNTFS_SECRET_TEST", "must-not-inherit", 1)
        defer { unsetenv("MACNTFS_SECRET_TEST") }
        let child = try UserEngineProcess(executable: URL(fileURLWithPath: "/usr/bin/python3"), descriptor: handle.fileDescriptor,
            arguments: ["-c", code, output.path, String(unrelated)], environment: ["MACNTFS_DEVICE_FD": "3", "PATH": "/usr/bin:/bin"])
        let deadline = Date().addingTimeInterval(10)
        while child.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertFalse(child.isRunning)
        XCTAssertEqual(child.exitStatus, 0)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        XCTAssertEqual(data["content"] as? String, "capability")
        XCTAssertEqual(data["capability"] as? String, "3")
        XCTAssertEqual(data["leak"] as? Bool, false)
        XCTAssertTrue(data["ambient"] is NSNull)
        XCTAssertGreaterThanOrEqual(fcntl(handle.fileDescriptor, F_GETFD), 0)
    }
    func testStandardInputIsNotAcceptedAsDeviceCapability() {
        XCTAssertThrowsError(try UserEngineProcess(executable: URL(fileURLWithPath: "/usr/bin/true"), descriptor: 0,
            arguments: [], environment: [:]))
    }
}
