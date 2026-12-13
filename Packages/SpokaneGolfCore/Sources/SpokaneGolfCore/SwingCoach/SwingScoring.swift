import Foundation

/// The 0...100 swing score. Each metric that is reliable in the current camera view carries a weight and a shortfall;
/// the score is `round(100 × (1 − Σ w·shortfall / Σ w))` over the metrics actually scored, so a view that cannot
/// measure a metric is judged on the rest without being punished or flattered for the gap.
///
/// Weights (the same for a metric in both camera views):
///   shared:      shoulder turn 0.30, tempo 0.25, head travel 0.15
///   down only:   hip turn 0.15, early extension (hip shift toward the ball) 0.15
/// A swing whose only faults are the down-the-line-only ones scores lower down the line than face on, because face on
/// cannot see them (the sample early-extension swing reads 60 down the line and 68 face on); swings whose shared
/// metrics are good score within a few points of each other. Face on does not score hip turn (not measurable) or hip slide (informational).
///
/// Shortfall is 0 for a value that shows inside its band (band edges inclusive, see `SwingMetric.displayedValue`) and
/// grows linearly to 1 at an outer limit on the side it missed. Only readings with `displayState != .informational`
/// are scored: a saturated, impossible or angled-camera reading never moves the score.
public enum SwingScoring {
    struct Rule {
        let weight: Double
        /// Value at which the shortfall reaches 1 below the band and above it.
        let lowerLimit: Double
        let upperLimit: Double
    }

    static func rule(for kind: SwingMetricKind) -> Rule? {
        switch kind {
        case .shoulderTurnAtTop: return Rule(weight: 0.30, lowerLimit: 45, upperLimit: 125)
        case .tempoRatio: return Rule(weight: 0.25, lowerLimit: SwingReliability.tempoRange.lowerBound, upperLimit: SwingReliability.tempoRange.upperBound)
        case .headVerticalTravel: return Rule(weight: 0.15, lowerLimit: 0, upperLimit: SwingReliability.maximumHeadTravelInches)
        case .hipTurnAtTop: return Rule(weight: 0.15, lowerLimit: 15, upperLimit: 75)
        case .hipShiftTowardBall: return Rule(weight: 0.15, lowerLimit: -SwingReliability.maximumHipShiftInches, upperLimit: SwingReliability.maximumHipShiftInches)
        case .hipSlideTowardTarget: return nil
        }
    }

    /// 0 in range ... 1 clearly bad, or nil when the metric is not scored.
    static func shortfall(_ metric: SwingMetric) -> Double? {
        guard metric.displayState != .informational, let rule = rule(for: metric.kind) else { return nil }
        let shown = metric.displayedValue
        let band = metric.reference
        if shown < band.lower { return min(1, max(0, (band.lower - shown) / (band.lower - rule.lowerLimit))) }
        if shown > band.upper { return min(1, max(0, (shown - band.upper) / (rule.upperLimit - band.upper))) }
        return 0
    }

    /// Kinds that count toward the score of these metrics.
    static func scored(_ metrics: [SwingMetric]) -> [(metric: SwingMetric, weight: Double, shortfall: Double)] {
        metrics.compactMap { metric in
            guard let rule = rule(for: metric.kind), let miss = shortfall(metric) else { return nil }
            return (metric, rule.weight, miss)
        }
    }

    /// 0...100. Nil when no metric was reliable enough to score.
    public static func score(_ metrics: [SwingMetric]) -> Int? {
        let items = scored(metrics)
        let total = items.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        let lost = items.reduce(0) { $0 + $1.weight * $1.shortfall }
        return Int((100 * (1 - lost / total)).rounded())
    }

    /// Points a metric costs the score (its share of the weighted shortfall), 0 when it is in range or not scored.
    static func pointsLost(_ kind: SwingMetricKind, in metrics: [SwingMetric]) -> Double {
        let items = scored(metrics)
        let total = items.reduce(0) { $0 + $1.weight }
        guard total > 0, let item = items.first(where: { $0.metric.kind == kind }) else { return 0 }
        return 100 * item.weight * item.shortfall / total
    }
}

/// Limits past which a reading is treated as a measurement artifact rather than a swing fault.
enum SwingReliability {
    /// A hip move bigger than this either way, in inches, is not believable from one 2D camera. 4.5 in is the sample
    /// early-extension swing and the real fixtures reach 3.7, so the cap sits above them.
    static let maximumHipShiftInches = 5.0
    /// Tempo outside this range means Address or Top was picked wrong, not that the golfer swings that way.
    static let tempoRange: ClosedRange<Double> = 1.5...6.0
    /// Head travel over this, in inches, is nose tracking or head tilt, not head movement.
    static let maximumHeadTravelInches = 4.0
    /// Down the line, an Address shoulder width (seen / true) at or above this means the camera is off the target line,
    /// so sideways hip motion no longer maps onto the ball direction. Real clean clips read 0.02 to 0.16.
    static let angledCameraRatio = 0.35
    /// A metric needs at least this share of its supporting joints tracked in the frames read around its keyframe.
    static let minimumCoverage = 0.6
}
