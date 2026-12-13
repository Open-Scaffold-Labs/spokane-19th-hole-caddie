import Foundation

/// A horizontal span in window coordinates (x from the window's leading edge).
public struct PaneFrame: Equatable, Sendable {
    public let minX: Double
    public let width: Double
    public var maxX: Double { minX + width }

    public init(minX: Double, width: Double) {
        self.minX = minX
        self.width = max(0, width)
    }

    public init(minX: Double, maxX: Double) {
        self.init(minX: minX, width: maxX - minX)
    }
}

public enum LayoutMode: Equatable, Sendable {
    case singlePane
    /// `gutter` is the 40 pt fold division centered on the window center. `leading` and `trailing` end and start at the
    /// edges of the keep-out band (gutter plus a 20 pt margin each side) and are already inside the safe area.
    case twoPane(leading: PaneFrame, gutter: PaneFrame, trailing: PaneFrame)
}

/// STD-22 iPhone Duo rules. All inputs are window geometry, never screen or device checks.
///
/// Sheet and dialog rule: in two-pane (Book) pose a modal sheet, popover or confirmation must anchor inside a single
/// pane and never straddle the hinge. v1 has none; any added later must be presented from within its pane's frame.
public enum DuoLayoutRules {
    public static let splitThresholdPt: Double = 760
    public static let foldGutterPt: Double = 40
    public static let foldMarginPt: Double = 20
    /// Reference keep-out band for the 951 pt open display. Use `foldExclusionBand(forWindowWidth:)` for real layout.
    public static let foldExclusionBand: ClosedRange<Double> = 435...515
    public static let rightRailSafeInsetPt: Double = 84
    public static let minTouchTargetPt: Double = 44

    /// The physical fold sits at the window center, snapped down to a whole point. The band is the 40 pt gutter plus
    /// a 20 pt margin each side: center-40...center+40.
    public static func foldExclusionBand(forWindowWidth width: Double) -> ClosedRange<Double> {
        let center = (max(0, width) / 2).rounded(.down)
        let half = foldGutterPt / 2 + foldMarginPt
        return (center - half)...(center + half)
    }

    /// Single pane below 760 pt of window width. At 760 pt and up, two panes sit either side of the keep-out band
    /// derived from the full window width, then are clipped to the safe area.
    public static func layoutMode(
        forWindowWidth width: Double, trailingSafeInset: Double = 0, leadingSafeInset: Double = 0
    ) -> LayoutMode {
        guard width >= splitThresholdPt else { return .singlePane }
        let band = foldExclusionBand(forWindowWidth: width)
        let safeMinX = max(0, leadingSafeInset)
        let safeMaxX = max(safeMinX, width - max(0, trailingSafeInset))
        let leading = PaneFrame(minX: safeMinX, maxX: min(band.lowerBound, safeMaxX))
        let trailingMin = min(max(band.upperBound, safeMinX), safeMaxX)
        let trailing = PaneFrame(minX: trailingMin, maxX: safeMaxX)
        let gutter = PaneFrame(minX: band.lowerBound + foldMarginPt, width: foldGutterPt)
        return .twoPane(leading: leading, gutter: gutter, trailing: trailing)
    }

    /// False when a control would sit in the fold exclusion band while two panes are showing.
    /// Frames that only touch the band edge are allowed.
    public static func isInteractiveFrameAllowed(minX: Double, maxX: Double, windowWidth: Double) -> Bool {
        guard windowWidth >= splitThresholdPt else { return true }
        let band = foldExclusionBand(forWindowWidth: windowWidth)
        return !(maxX > band.lowerBound && minX < band.upperBound)
    }

    public static func meetsMinTouchTarget(width: Double, height: Double) -> Bool {
        width >= minTouchTargetPt && height >= minTouchTargetPt
    }
}
