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
    /// Single-pane windows wide relative to their height (e.g. a short, wide outer display) move controls
    /// into a vertical side column to preserve vertical space for content.
    public static let sideRailAspectThreshold: Double = 0.62
    /// Width of the far-right vertical control column on Duo open and closed layouts. 100 pt keeps every cell of the
    /// paired (icon-only) column at least 44 pt wide: (100 - 2 x 3 pt padding - 2 pt gap) / 2 = 46 pt.
    public static let controlColumnWidthPt: Double = 100
    /// Narrowest control column that still gives paired cells 44 pt: 2 x 44 + 2 pt gap + 2 x 3 pt padding = 96 pt.
    public static let minPairedColumnWidthPt: Double = 96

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

    /// True when the window should place controls in a vertical side column rather than a bottom tab bar
    /// and floating overlays (two-pane windows, or short/wide single-pane windows such as the closed Duo display).
    public static func usesSideControlRail(windowWidth: Double, windowHeight: Double) -> Bool {
        guard windowHeight > 0 else { return false }
        if windowWidth >= splitThresholdPt { return true }
        return (windowWidth / windowHeight) >= sideRailAspectThreshold
    }
}
