import XCTest
@testable import MacNTFSCore

final class MediaIdentityTests: XCTestCase {
    func testInvalidDeviceNameIsRejectedBeforeIOKitMatching() {
        for name in ["", "disk1", "/dev/disk1s1", "../disk1s1", "disk1s1,ro"] {
            XCTAssertThrowsError(try MediaIdentity.registryID(for: name))
        }
    }
    func testCurrentKernelPartitionHasStableNonzeroInstanceID() throws {
        let sources = try MountTable.read().map { String($0.source.dropFirst(5)) }.filter(Volume.isValidPartition)
        guard let bsd = sources.first(where: { (try? MediaIdentity.registryID(for: $0)) != nil }) else {
            throw XCTSkip("No kernel BSD partition available for metadata-only lookup")
        }
        let id = try MediaIdentity.registryID(for: bsd)
        XCTAssertNotEqual(id, 0); XCTAssertEqual(try MediaIdentity.registryID(for: bsd), id)
    }
}
