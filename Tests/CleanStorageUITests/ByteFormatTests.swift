import XCTest
@testable import CleanStorageUI

final class ByteFormatTests: XCTestCase {
    func testFormatsZeroAndKilobytes() {
        XCTAssertEqual(ByteFormat.string(0), "0 KB")
        XCTAssertTrue(ByteFormat.string(136).contains("136"))
        XCTAssertFalse(ByteFormat.string(4096).isEmpty)
        XCTAssertFalse(ByteFormat.string(1_048_576).isEmpty)
    }

    func testFormatsGigabytes() {
        XCTAssertEqual(ByteFormat.gigabytes(0), "0.00 GB")
        XCTAssertEqual(ByteFormat.gigabytes(500_000), "< 0.01 GB")
        XCTAssertEqual(ByteFormat.gigabytes(1_500_000_000), "1.50 GB")
        XCTAssertEqual(ByteFormat.gigabytes(256_000_000_000), "256.00 GB")
    }
}
