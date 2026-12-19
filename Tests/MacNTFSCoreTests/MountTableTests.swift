import XCTest
@testable import MacNTFSCore

final class MountTableTests: XCTestCase {
    func testCachedKernelSnapshotContainsRootWithoutQueryingADevice() throws {
        let records = try MountTable.read()
        let root = try XCTUnwrap(records.first { $0.point == "/" })
        XCTAssertFalse(root.source.isEmpty); XCTAssertFalse(root.kind.isEmpty)
        XCTAssertEqual(try MountTable.mounted(at: "/")?.source, root.source)
    }
    func testOrdinaryDirectoryDoesNotMasqueradeAsAMountPoint() throws {
        let point = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: point, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: point) }
        XCTAssertNil(try MountTable.mounted(at: point.path))
    }
}
