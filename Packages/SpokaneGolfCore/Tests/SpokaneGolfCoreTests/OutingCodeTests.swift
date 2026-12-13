import XCTest
@testable import SpokaneGolfCore

final class OutingCodeTests: XCTestCase {
    func testNormalizesCaseSpacesAndDashes() {
        XCTAssertEqual(OutingCode("spk-4f7k ")?.value, "SPK4F7K")
        XCTAssertEqual(OutingCode("abcd")?.value, "ABCD")
    }

    func testRejectsTooShortTooLongAndNonASCII() {
        XCTAssertNil(OutingCode("abc"))
        XCTAssertNil(OutingCode("abcdefghi"))
        XCTAssertNil(OutingCode("ab cd é"))
        XCTAssertNil(OutingCode(""))
    }

    func testGeneratedCodesAreValidAndFreeOfLookAlikes() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let code = OutingCode.generate(using: &rng)
            XCTAssertEqual(code.value.count, OutingCode.length)
            XCTAssertNotNil(OutingCode(code.value))
            XCTAssertTrue(code.value.allSatisfy { OutingCode.alphabet.contains($0) })
            XCTAssertFalse(code.value.contains { "01OIL".contains($0) })
        }
    }

    func testDisplayAddsADash() {
        XCTAssertEqual(OutingCode("SPK4F7")?.display, "SPK-4F7")
        XCTAssertEqual(OutingCode("ABC1")?.display, "ABC-1")
    }

    func testFinishCompletesOnboardingWithoutSkipFlag() {
        var state = OnboardingState()
        state.finish()
        XCTAssertTrue(state.isComplete)
        XCTAssertFalse(state.wasSkipped)
    }
}
