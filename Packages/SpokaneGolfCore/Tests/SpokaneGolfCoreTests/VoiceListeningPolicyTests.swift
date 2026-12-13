import XCTest
@testable import SpokaneGolfCore

final class VoiceListeningPolicyTests: XCTestCase {
    func testWakePhraseListensOnlyWhenEnabledInARoundAndOnScreen() {
        XCTAssertTrue(VoiceListeningPolicy.shouldListenForWakePhrase(heySpokaneEnabled: true, roundActive: true, phase: .active))
        XCTAssertFalse(VoiceListeningPolicy.shouldListenForWakePhrase(heySpokaneEnabled: false, roundActive: true, phase: .active), "off by default")
        XCTAssertFalse(VoiceListeningPolicy.shouldListenForWakePhrase(heySpokaneEnabled: true, roundActive: false, phase: .active), "needs an active round")
    }

    func testNeverListensWhenTheAppIsNotActive() {
        for phase in [VoiceListeningPolicy.Phase.inactive, .background] {
            XCTAssertFalse(VoiceListeningPolicy.shouldListenForWakePhrase(heySpokaneEnabled: true, roundActive: true, phase: phase))
            XCTAssertFalse(VoiceListeningPolicy.mayHoldMicrophone(phase: phase))
        }
        XCTAssertTrue(VoiceListeningPolicy.mayHoldMicrophone(phase: .active))
    }

    func testHeySpokaneIsOffByDefault() {
        XCTAssertFalse(VoiceCaddieSettings().heySpokaneEnabled)
    }
}
