import XCTest
@testable import SpokaneGolfCore

/// CTO Option A: press-count cap and direct Press stake validation.
final class PressGuardTests: XCTestCase {
    private func presses(_ count: Int) throws -> [Press] {
        try (0..<count).map { i in try Press(startHole: (i % 9) + 1, segment: .front, stakeCents: 100) }
    }

    private func nassauJSON(presses: [Press]) throws -> Data {
        let config = try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: presses)
        return try JSONEncoder().encode(config)
    }

    func testEighteenPressesAccepted() throws {
        let config = try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: try presses(18))
        XCTAssertEqual(config.presses.count, 18)
        let decoded = try JSONDecoder().decode(NassauConfig.self, from: try nassauJSON(presses: try presses(18)))
        XCTAssertEqual(decoded, config)
    }

    func testNineteenPressesRejectedOnInit() throws {
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: try presses(19))) {
            XCTAssertEqual($0 as? GameConfigError, .tooManyPresses(19))
        }
    }

    func testNineteenPressesRejectedOnDecode() throws {
        let eighteen = try presses(18)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try nassauJSON(presses: eighteen)) as? [String: Any])
        var list = try XCTUnwrap(object["presses"] as? [[String: Any]])
        list.append(try XCTUnwrap(list.first))
        object["presses"] = list
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(NassauConfig.self, from: data)) {
            XCTAssertEqual($0 as? GameConfigError, .tooManyPresses(19))
        }
    }

    func testPressInitRejectsNegativeStakes() {
        for bad in [-1, Int.min] {
            XCTAssertThrowsError(try Press(startHole: 1, segment: .front, stakeCents: bad)) {
                XCTAssertEqual($0 as? GameConfigError, .negativeStake)
            }
        }
    }

    func testPressInitRejectsStakesAboveCap() {
        for bad in [100_001, Int.max] {
            XCTAssertThrowsError(try Press(startHole: 1, segment: .front, stakeCents: bad)) {
                XCTAssertEqual($0 as? GameConfigError, .stakeTooLarge(bad))
            }
        }
    }

    func testPressInitAcceptsBoundaryStakes() throws {
        for stake in [0, 100_000] {
            let press = try Press(startHole: 1, segment: .overall, stakeCents: stake)
            XCTAssertEqual(press.stakeCents, stake)
            let decoded = try JSONDecoder().decode(Press.self, from: try JSONEncoder().encode(press))
            XCTAssertEqual(decoded, press)
        }
    }

    func testPressDecodeRejectsOutOfRangeStakes() throws {
        for (bad, expected) in [(-1, GameConfigError.negativeStake), (100_001, GameConfigError.stakeTooLarge(100_001))] {
            let json = #"{"startHole":1,"segment":"front","stakeCents":\#(bad)}"#
            XCTAssertThrowsError(try JSONDecoder().decode(Press.self, from: Data(json.utf8))) {
                XCTAssertEqual($0 as? GameConfigError, expected)
            }
        }
    }
}
