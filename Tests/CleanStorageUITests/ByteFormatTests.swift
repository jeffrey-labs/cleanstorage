import XCTest
@testable import CleanStorageUI

final class ByteFormatTests: XCTestCase {
    func testFormatsZeroAndKilobytes() {
        XCTAssertEqual(ByteFormat.string(0), "0 KB")
        XCTAssertTrue(ByteFormat.string(136).contains("136"))
        XCTAssertFalse(ByteFormat.string(4096).isEmpty)
        XCTAssertFalse(ByteFormat.string(1_048_576).isEmpty)
    }
}
