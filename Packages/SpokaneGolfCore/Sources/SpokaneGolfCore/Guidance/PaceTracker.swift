import Foundation

/// A delay the golfer was told about, such as by the starter. Typed in by the golfer, kept on this phone only.
public struct PaceNotice: Equatable, Codable, Sendable {
    public static let allowedRange = 0...180

    public let delayMinutes: Int

    /// nil when the minutes are outside 0...180.
    public init?(delayMinutes: Int) {
        guard Self.allowedRange.contains(delayMinutes) else { return nil }
        self.delayMinutes = delayMinutes
    }
}

public struct PaceStatus: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case notStarted
        case ahead(minutes: Int)
        case onPace
        case behind(minutes: Int)
    }

    public let kind: Kind
    /// The hole a typical-length round would have the golfer on by now.
    public let expectedHole: Int
    public let elapsedMinutes: Int
    public let targetMinutes: Int
    public let sentence: String
}

/// Compares the round so far with a typical-length round. Information for the golfer, not a rule: the target is a
/// configurable typical length, not a City figure. Time is injected, so it is deterministic.
///
/// A hole counts as on schedule from the moment the holes before it should be done until its own time slot ends. So while
/// a golfer plays hole N the status only moves to "behind" once that hole is later than its slot, never mid-hole.
public struct PaceTracker: Equatable, Sendable {
    public static let defaultTargetMinutesFor18 = CheckInGuidance.typical.typicalRoundMinutes18
    public static let onPaceToleranceMinutes = 5

    public let roundStart: Date
    public let holesInRound: Int
    public let targetMinutesFor18: Int
    public let notice: PaceNotice?

    public init(roundStart: Date, holesInRound: Int = 18, targetMinutesFor18: Int = PaceTracker.defaultTargetMinutesFor18, notice: PaceNotice? = nil) {
        self.roundStart = roundStart
        self.holesInRound = holesInRound <= 9 ? 9 : 18
        self.targetMinutesFor18 = max(targetMinutesFor18, 18)
        self.notice = notice
    }

    public var baseTargetMinutes: Int { holesInRound == 9 ? targetMinutesFor18 / 2 : targetMinutesFor18 }
    public var delayMinutes: Int { notice?.delayMinutes ?? 0 }
    /// Target total including a delay the golfer noted.
    public var targetMinutes: Int { baseTargetMinutes + delayMinutes }
    public var minutesPerHole: Double { Double(baseTargetMinutes) / Double(holesInRound) }

    public func status(currentHole: Int, holesCompleted: Int, now: Date) -> PaceStatus {
        let elapsed = now.timeIntervalSince(roundStart) / 60
        let effective = max(0, elapsed - Double(delayMinutes))
        let completed = min(max(holesCompleted, 0), holesInRound)
        let hole = min(max(currentHole, 1), holesInRound)
        let expectedHole = min(holesInRound, Int(effective / minutesPerHole) + 1)
        let elapsedWhole = max(0, Int(elapsed.rounded(.down)))
        let delayNote = delayMinutes > 0 ? " That allows \(delayMinutes) minutes for the delay you noted." : ""

        func make(_ kind: PaceStatus.Kind, _ sentence: String) -> PaceStatus {
            PaceStatus(kind: kind, expectedHole: expectedHole, elapsedMinutes: elapsedWhole, targetMinutes: targetMinutes, sentence: sentence)
        }

        if elapsed <= 0 || (completed == 0 && hole <= 1 && effective <= minutesPerHole) {
            return make(.notStarted, "Pace shows once you finish hole 1. A typical \(holesInRound)-hole round is about \(Self.durationText(baseTargetMinutes)).")
        }
        let slotStart = Double(completed) * minutesPerHole
        let slotEnd = completed >= holesInRound ? slotStart : Double(completed + 1) * minutesPerHole
        let tolerance = Double(Self.onPaceToleranceMinutes)
        let guide = " This is a guide from a typical round length, not a rule."
        if effective < slotStart - tolerance {
            let minutes = Int((slotStart - effective).rounded())
            return make(.ahead(minutes: minutes), "You are about \(minutes) minutes ahead of a typical pace.\(delayNote)\(guide)")
        }
        if effective > slotEnd + tolerance {
            let minutes = Int((effective - slotEnd).rounded())
            return make(.behind(minutes: minutes),
                        "You are about \(minutes) minutes behind a typical pace. A typical pace would have you on hole \(expectedHole) by now.\(delayNote)\(guide)")
        }
        return make(.onPace, "You are on a typical pace.\(delayNote)\(guide)")
    }

    public static func durationText(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}
