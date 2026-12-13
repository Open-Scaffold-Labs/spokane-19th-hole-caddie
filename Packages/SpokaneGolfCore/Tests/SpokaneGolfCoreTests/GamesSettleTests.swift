import XCTest
@testable import SpokaneGolfCore

final class GamesSettleTests: XCTestCase {
    func testCombineSumsNets() {
        let c = SettleTheTab.combine([["a": 500, "b": -500], ["a": -200, "c": 200], [:]])
        XCTAssertEqual(c, ["a": 300, "b": -500, "c": 200])
    }

    func testSimpleTransfer() {
        let t = SettleTheTab.transfers(for: ["a": -1250, "b": 1250])
        XCTAssertEqual(t, [TabTransfer(from: "a", to: "b", cents: 1250)])
        XCTAssertEqual(SettleTheTab.lines(t, names: ["a": "Dana", "b": "Mike"]), ["Dana pays Mike $12.50"])
    }

    func testLargestDebtorPaysLargestCreditorAndClears() {
        let net: [String: Cents] = ["a": -700, "b": -300, "c": 600, "d": 400]
        let t = SettleTheTab.transfers(for: net)
        XCTAssertEqual(t.first, TabTransfer(from: "a", to: "c", cents: 600))
        var left = net
        for x in t { left[x.from, default: 0] += x.cents; left[x.to, default: 0] -= x.cents }
        XCTAssertTrue(left.values.allSatisfy { $0 == 0 })
        XCTAssertLessThanOrEqual(t.count, 3)
    }

    func testDeterministicTieBreakByPlayerID() {
        let net: [String: Cents] = ["z": -500, "y": -500, "b": 500, "a": 500]
        let t1 = SettleTheTab.transfers(for: net)
        XCTAssertEqual(t1, [TabTransfer(from: "y", to: "a", cents: 500), TabTransfer(from: "z", to: "b", cents: 500)])
        XCTAssertEqual(t1, SettleTheTab.transfers(for: net))
    }

    func testUnbalancedInput() {
        let net: [String: Cents] = ["a": -300, "b": 500]
        XCTAssertEqual(SettleTheTab.unbalancedCents(net), 200)
        let t = SettleTheTab.transfers(for: net)
        XCTAssertEqual(t, [TabTransfer(from: "a", to: "b", cents: 300)])
        XCTAssertEqual(SettleTheTab.unbalancedCents(["a": -1, "b": 1]), 0)
    }

    func testEmptyAndZeroNets() {
        XCTAssertTrue(SettleTheTab.transfers(for: [:]).isEmpty)
        XCTAssertTrue(SettleTheTab.transfers(for: ["a": 0, "b": 0]).isEmpty)
    }

    func testLargeValuesDoNotOverflow() {
        let big = Int.max / 4
        let t = SettleTheTab.transfers(for: ["a": -big, "b": big])
        XCTAssertEqual(t.first?.cents, big)
    }

    func testLinesFallBackToIDAndFormatNegativeFree() {
        let lines = SettleTheTab.lines([TabTransfer(from: "p1", to: "p2", cents: 5)], names: [:])
        XCTAssertEqual(lines, ["p1 pays p2 $0.05"])
    }

    func testEndToEndAcrossGames() throws {
        let skins = GameEngine.settleSkins(try SkinsConfig(playerIDs: ["a", "b", "c"], stakeCents: 100), scores: ["a": GT.all(4), "b": GT.all(5), "c": GT.all(5)])
        let st = StablefordEngine.evaluate(try StablefordConfig(playerIDs: ["a", "b", "c"], stakeCents: 300), scores: ["a": GT.all(5), "b": GT.all(4), "c": GT.all(4)], pars: GT.pars)
        let tab = SettleTheTab.combine([skins.netCents, st.netCents])
        XCTAssertEqual(SettleTheTab.unbalancedCents(tab), 0)
        var left = tab
        for x in SettleTheTab.transfers(for: tab) { left[x.from, default: 0] += x.cents; left[x.to, default: 0] -= x.cents }
        XCTAssertTrue(left.values.allSatisfy { $0 == 0 })
    }

    func testTransferCodable() throws {
        let t = TabTransfer(from: "a", to: "b", cents: 42)
        XCTAssertEqual(try JSONDecoder().decode(TabTransfer.self, from: JSONEncoder().encode(t)), t)
    }
}
