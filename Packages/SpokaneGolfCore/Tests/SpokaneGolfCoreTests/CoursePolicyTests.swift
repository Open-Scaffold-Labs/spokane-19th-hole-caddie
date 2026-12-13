import XCTest
@testable import SpokaneGolfCore

final class CoursePolicyTests: XCTestCase {
    func testEveryCourseShipsWithTheCartRuleNotYetConfirmed() {
        for course in SpokaneCourse.allCases {
            let pack = CoursePolicyPack.pack(for: course)
            XCTAssertEqual(pack.cartRule.status, .notYetConfirmed)
            XCTAssertEqual(pack.cartRule.statement, CartRule.notConfirmedText)
        }
        XCTAssertTrue(CartRule.notConfirmedText.contains("age or driver's-licence requirement"))
        XCTAssertTrue(CartRule.notConfirmedText.contains("Call the pro shop before you book a cart."))
    }

    func testProShopPhonesMatchTheCityPage() {
        XCTAssertEqual(ProShopContact.contact(for: .downriver).phone, "509-327-5269")
        XCTAssertEqual(ProShopContact.contact(for: .esmeralda).phone, "509-487-6291")
        XCTAssertEqual(ProShopContact.contact(for: .indianCanyon).phone, "509-747-5353")
        XCTAssertEqual(ProShopContact.contact(for: .creekAtQualchan).phone, "509-448-9317")
    }

    func testConfirmedCartRuleRendersProminentlyInOneLineOfData() {
        let rule = CartRule(status: .confirmed(CartRequirement(minimumAge: 25, requiresDriversLicence: true, sourceNote: "Pro shop call", reviewedOn: "2027-01-05")))
        let rules: [SpokaneCourse: CartRule] = [.creekAtQualchan: rule]
        let pack = CoursePolicyPack.pack(for: .creekAtQualchan, cartRules: rules)
        XCTAssertEqual(pack.beforeYouGoLines.first, "Carts: drivers must be at least 25 and show a valid driver's licence")
        let notice = CartBookingNotice(course: .creekAtQualchan, cartRules: rules)
        XCTAssertEqual(notice.lines.first, "Carts: drivers must be at least 25 and show a valid driver's licence")
        XCTAssertTrue(notice.lines.contains("Pro shop call (checked 2027-01-05)"))
        // A course without an entry stays unconfirmed.
        XCTAssertEqual(CoursePolicyPack.pack(for: .downriver, cartRules: rules).cartRule.status, .notYetConfirmed)
    }

    func testConfirmedWordingVariants() {
        func statement(_ age: Int?, _ licence: Bool) -> String {
            CartRule(status: .confirmed(CartRequirement(minimumAge: age, requiresDriversLicence: licence, sourceNote: "n", reviewedOn: "d"))).statement
        }
        XCTAssertEqual(statement(18, false), "Carts: drivers must be at least 18")
        XCTAssertEqual(statement(nil, true), "Carts: drivers must show a valid driver's licence")
        XCTAssertEqual(statement(nil, false), "Carts: no minimum age or driver's-licence requirement")
    }

    func testCartRuleRoundTripsThroughJSON() throws {
        let rule = CartRule(status: .confirmed(CartRequirement(minimumAge: 16, requiresDriversLicence: true, sourceNote: "n", reviewedOn: "2027-01-01")))
        let data = try JSONEncoder().encode([rule, .notYetConfirmed])
        XCTAssertEqual(try JSONDecoder().decode([CartRule].self, from: data), [rule, .notYetConfirmed])
    }

    func testCartNoticeOrderPutsTheCartRuleFirst() {
        let notice = CartBookingNotice(course: .downriver)
        XCTAssertEqual(notice.lines.first, CartRule.notConfirmedText)
        XCTAssertEqual(notice.lines[1], "Downriver pro shop: 509-327-5269")
        XCTAssertEqual(notice.acknowledgementLabel, "I've read the cart rules for Downriver")
        XCTAssertEqual(CoursePolicyPack.pack(for: .esmeralda).beforeYouGoLines.first, CartRule.notConfirmedText)
    }

    func testBookingRulesTextUsesOnlyPublishedFactsAndNoAmounts() {
        let pack = CoursePolicyPack.pack(for: .indianCanyon)
        let text = pack.bookingRuleLines.joined(separator: " ")
        XCTAssertTrue(text.contains("7 days ahead at 2 p.m."))
        XCTAssertTrue(text.contains("2 foursomes per person per day"))
        XCTAssertTrue(text.contains("credit card is required"))
        XCTAssertTrue(text.contains("24 hours' notice, or 3 hours if you booked for same-day play"))
        XCTAssertTrue(text.contains("no-show fee per player"))
        XCTAssertTrue(text.contains("pre-book rate"))
        XCTAssertFalse(pack.beforeYouGoLines.joined().contains("$"))
        XCTAssertTrue(pack.beforeYouGoLines.contains("Discounts are applied at check-in on the day."))
    }

    func testCheckInAndRoundLengthAreLabelledAsTypical() {
        XCTAssertTrue(CheckInGuidance.typical.arrivalLine.contains("30 minutes"))
        XCTAssertTrue(CheckInGuidance.typical.arrivalLine.contains("typical, not City-published"))
        XCTAssertTrue(CheckInGuidance.typical.roundLengthLine.contains("4 h 15 min"))
        XCTAssertEqual(CheckInGuidance.typical.typicalRoundMinutes(holes: 9), 127)
    }

    func testTerrainGuideIsGolferReportedAndPerCourse() {
        for course in SpokaneCourse.allCases {
            XCTAssertTrue(TerrainGuide.guide(for: course)?.text.hasPrefix("Golfers describe") ?? false, course.rawValue)
        }
        XCTAssertTrue(TerrainGuide.guide(for: .indianCanyon)!.text.contains("carts help"))
        XCTAssertTrue(TerrainGuide.guide(for: .creekAtQualchan)!.text.contains("Check each hole card"))
        XCTAssertTrue(TerrainGuide.guide(for: .downriver)!.text.contains("starter"))
        XCTAssertTrue(TerrainGuide.guide(for: .esmeralda)!.text.contains("lessons"))
    }

    func testPoliciesCoverExactlyTheFourCityCourses() {
        XCTAssertEqual(CoursePolicyPack.all.map(\.course), SpokaneCourse.allCases)
        XCTAssertEqual(CoursePolicyData.cartRules.count, 4)
    }
}
