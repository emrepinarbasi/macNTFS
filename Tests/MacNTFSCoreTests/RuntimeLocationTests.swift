import XCTest
@testable import MacNTFSCore

final class RuntimeLocationTests: XCTestCase {
    func testOfficialInstallerAndLegacyLayoutsAreRecognized() {
        XCTAssertTrue(RuntimeLocation.allowed(URL(fileURLWithPath: "/usr/local/lib/libfuse.2.dylib")))
        XCTAssertTrue(RuntimeLocation.allowed(URL(fileURLWithPath: "/Library/Filesystems/macfuse.fs/Contents/Frameworks/libfuse.2.dylib")))
    }
    func testUserWritableAndLookalikePathsAreNotTrusted() {
        for path in ["/Users/test/libfuse.2.dylib", "/private/tmp/libfuse.2.dylib", "/usr/local/lib/other.dylib", "/Library/Filesystems/macfuse.fs.fake/libfuse.2.dylib", "/Library/Filesystems/macfuse.fs/../../../../tmp/libfuse.2.dylib"] {
            XCTAssertFalse(RuntimeLocation.allowed(URL(fileURLWithPath: path)), path)
        }
    }
}
