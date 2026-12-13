import XCTest
@testable import SpokaneGolfCore

final class NumberWordsTests: XCTestCase {
    func testSingleValues() {
        XCTAssertEqual(NumberWords.values(in: ["twelve"]), [12])
        XCTAssertEqual(NumberWords.values(in: ["three"]), [3])
        XCTAssertEqual(NumberWords.values(in: ["165"]), [165])
        XCTAssertEqual(NumberWords.values(in: ["sixty", "five"]), [65])
        XCTAssertEqual(NumberWords.values(in: ["twenty"]), [20])
    }

    func testHundredsForms() {
        XCTAssertEqual(NumberWords.values(in: ["one", "sixty", "five"]), [165])
        XCTAssertEqual(NumberWords.values(in: ["a", "hundred", "sixty", "five"]), [165])
        XCTAssertEqual(NumberWords.values(in: ["one", "hundred", "sixty", "five"]), [165])
        XCTAssertEqual(NumberWords.values(in: ["two", "forty"]), [240])
        XCTAssertEqual(NumberWords.values(in: ["three", "fifty"]), [350])
        XCTAssertEqual(NumberWords.values(in: ["hundred"]), [100])
        XCTAssertEqual(NumberWords.values(in: ["two", "fifteen"]), [215])
    }

    func testDigitByDigit() {
        XCTAssertEqual(NumberWords.values(in: ["one", "six", "five"]), [165])
        XCTAssertEqual(NumberWords.values(in: ["two", "four", "zero"]), [240])
    }

    func testOrdinalsConvert() {
        XCTAssertEqual(NumberWords.cardinal(forOrdinal: "sixth"), "six")
        XCTAssertNil(NumberWords.cardinal(forOrdinal: "tenth"))
    }

    func testIsNumberWord() {
        XCTAssertTrue(NumberWords.isNumberWord("forty"))
        XCTAssertTrue(NumberWords.isNumberWord("7"))
        XCTAssertFalse(NumberWords.isNumberWord("iron"))
        XCTAssertFalse(NumberWords.isNumberWord("12345"))
    }
}
