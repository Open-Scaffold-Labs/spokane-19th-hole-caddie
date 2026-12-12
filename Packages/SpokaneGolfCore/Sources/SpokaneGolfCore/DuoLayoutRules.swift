import Foundation

public enum LayoutMode: Equatable, Sendable {
    case singlePane
    case twoPane(leftWidth: Double, gutterWidth: Double, rightWidth: Double)
}

/// STD-22 iPhone Duo rules. All inputs are window geometry, never screen or device checks.
public enum DuoLayoutRules {
    public static let splitThresholdPt: Double = 760
    public static let foldGutterPt: Double = 40
    public static let foldExclusionBand: ClosedRange<Double> = 435...515
    public static let rightRailSafeInsetPt: Double = 84
    public static let minTouchTargetPt: Double = 44

    /// Single pane below 760 pt of window width. At 760 pt and up, two panes share the width left after the safe-area
    /// insets, split by a centered 40 pt gutter.
    public static func layoutMode(
        forWindowWidth width: Double, trailingSafeInset: Double = 0, leadingSafeInset: Double = 0
    ) -> LayoutMode {
        guard width >= splitThresholdPt else { return .singlePane }
        let usable = width - max(0, trailingSafeInset) - max(0, leadingSafeInset)
        let pane = max(0, (usable - foldGutterPt) / 2)
        return .twoPane(leftWidth: pane, gutterWidth: foldGutterPt, rightWidth: pane)
    }

    /// False when a control would sit in the fold exclusion band while two panes are showing.
    /// Frames that only touch the band edge are allowed.
    public static func isInteractiveFrameAllowed(minX: Double, maxX: Double, windowWidth: Double) -> Bool {
        guard windowWidth >= splitThresholdPt else { return true }
        let intersects = maxX > foldExclusionBand.lowerBound && minX < foldExclusionBand.upperBound
        return !intersects
    }

    /// Extra padding each pane needs on its fold-facing edge so interactive content stays out of the exclusion band.
    /// `leadingSafeInset` is the window x where the left pane starts. Zero for single pane.
    public static func foldContentInsets(for mode: LayoutMode, leadingSafeInset: Double = 0) -> (left: Double, right: Double) {
        guard case let .twoPane(leftWidth, gutterWidth, _) = mode else { return (0, 0) }
        let leftMaxX = leadingSafeInset + leftWidth
        let rightMinX = leftMaxX + gutterWidth
        return (max(0, leftMaxX - foldExclusionBand.lowerBound), max(0, foldExclusionBand.upperBound - rightMinX))
    }

    public static func meetsMinTouchTarget(width: Double, height: Double) -> Bool {
        width >= minTouchTargetPt && height >= minTouchTargetPt
    }
}
