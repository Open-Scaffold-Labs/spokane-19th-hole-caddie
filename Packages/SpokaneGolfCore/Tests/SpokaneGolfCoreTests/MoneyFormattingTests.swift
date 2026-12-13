import XCTest
@testable import SpokaneGolfCore

final class MoneyFormattingTests: XCTestCase {
    func testFormatting() {
        XCTAssertEqual(centsToDollarsString(-1250), "-$12.50")
        XCTAssertEqual(centsToDollarsString(1250), "$12.50")
        XCTAssertEqual(centsToDollarsString(0), "$0.00")
        XCTAssertEqual(centsToDollarsString(5), "$0.05")
        XCTAssertEqual(centsToDollarsString(-5), "-$0.05")
        XCTAssertEqual(centsToDollarsString(99), "$0.99")
        XCTAssertEqual(centsToDollarsString(100), "$1.00")
        XCTAssertEqual(centsToDollarsString(123_456), "$1234.56")
    }

    func testExtremesDoNotTrap() {
        XCTAssertEqual(centsToDollarsString(Int.max), "$92233720368547758.07")
        XCTAssertEqual(centsToDollarsString(Int.min), "-$92233720368547758.08")
    }
}
