import SpokaneGolfCore
import SwiftUI

/// Solid Yardage Book HUD colors — high contrast matte surfaces, zero frosted glass or blur.
enum PlayHUDPalette {
    static let carbon = Color(red: 0.102, green: 0.102, blue: 0.102)       // #1A1A1A
    static let carbonElevated = Color(red: 0.145, green: 0.145, blue: 0.145)
    static let carbonBorder = Color.white.opacity(0.18)
    static let cardWhite = Color.white                                      // #FFFFFF
    static let hudBlue = Color(red: 0.36, green: 0.67, blue: 1.0)
    static let mutedLight = Color.white.opacity(0.72)

    // Aerial Yardage Book stylized canvas turf & hazard palette
    static let deepRough = Color(red: 0.18, green: 0.30, blue: 0.20)
    static let outerRough = Color(red: 0.24, green: 0.39, blue: 0.25)
    static let fairway = Color(red: 0.33, green: 0.54, blue: 0.31)
    static let fairwayStripe = Color(red: 0.37, green: 0.59, blue: 0.34)
    static let greenSurface = Color(red: 0.43, green: 0.69, blue: 0.38)
    static let greenCollar = Color(red: 0.30, green: 0.50, blue: 0.29)
    static let bunkerSand = Color(red: 0.89, green: 0.85, blue: 0.74)
    static let bunkerEdge = Color(red: 0.73, green: 0.68, blue: 0.56)
    static let treeCanopy = Color(red: 0.13, green: 0.23, blue: 0.15)
    static let cartPath = Color(red: 0.75, green: 0.74, blue: 0.70).opacity(0.45)
    static let water = Color(red: 0.15, green: 0.37, blue: 0.54)
}

/// Full-bleed stylized Yardage Book aerial hole canvas used when live satellite survey data is unavailable
/// (offline, simulator, Competition Mode, or Sketch toggle). Renders crisp fairway, green, bunkers, tree lines,
/// contour arcs, and tee/green anchors underneath the exact same interactive HUD.
struct StylizedHoleCanvasView: View {
    let holeNumber: Int
    let par: Int
    let lengthYards: Int

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard w > 10, h > 10 else { return }

            // 1. Deep rough base
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PlayHUDPalette.deepRough))

            // 2. Subtle topographic contour rings across the rough
            let contourColor = Color.white.opacity(0.06)
            for i in 0..<7 {
                let insetX = CGFloat(i) * w * 0.06
                let insetY = CGFloat(i) * h * 0.05
                let rect = CGRect(x: -w * 0.15 + insetX, y: h * 0.06 + insetY, width: w * 1.3 - insetX * 2, height: h * 0.9 - insetY * 1.4)
                ctx.stroke(Path(ellipseIn: rect), with: .color(contourColor), lineWidth: 1)
            }

            // Gentle dogleg curve seeded deterministically by hole number
            let bendSign: CGFloat = holeNumber % 2 == 0 ? 1 : -1
            let bendAmount: CGFloat = par == 3 ? 0 : (holeNumber % 3 == 0 ? 0.075 : 0.045) * bendSign

            let teePt = CGPoint(x: w * NormalizedHolePoint.defaultTee.x, y: h * NormalizedHolePoint.defaultTee.y)
            let greenPt = CGPoint(x: w * NormalizedHolePoint.defaultGreen.x, y: h * NormalizedHolePoint.defaultGreen.y)
            let midX = w * (0.50 + bendAmount)
            let midY = h * 0.52

            // 3. Cart path along outer edge
            var pathLine = Path()
            pathLine.move(to: CGPoint(x: w * 0.18, y: h * 0.94))
            pathLine.addQuadCurve(to: CGPoint(x: w * 0.24, y: h * 0.08), control: CGPoint(x: w * 0.14, y: h * 0.50))
            ctx.stroke(pathLine, with: .color(PlayHUDPalette.cartPath), style: StrokeStyle(lineWidth: 5, lineCap: .round))

            // 4. Outer rough corridor
            var outerCorridor = Path()
            outerCorridor.move(to: CGPoint(x: teePt.x - w * 0.18, y: teePt.y + h * 0.06))
            outerCorridor.addQuadCurve(to: CGPoint(x: greenPt.x - w * 0.22, y: greenPt.y - h * 0.08),
                                       control: CGPoint(x: midX - w * 0.28, y: midY))
            outerCorridor.addLine(to: CGPoint(x: greenPt.x + w * 0.22, y: greenPt.y - h * 0.08))
            outerCorridor.addQuadCurve(to: CGPoint(x: teePt.x + w * 0.18, y: teePt.y + h * 0.06),
                                       control: CGPoint(x: midX + w * 0.28, y: midY))
            outerCorridor.closeSubpath()
            ctx.fill(outerCorridor, with: .color(PlayHUDPalette.outerRough))

            // 5. Sculpted fairway corridor (or tee-to-green apron on par 3)
            var fairwayPath = Path()
            let fwHalfW = w * (par == 3 ? 0.085 : 0.115)
            fairwayPath.move(to: CGPoint(x: teePt.x - fwHalfW * 0.65, y: teePt.y - h * 0.04))
            fairwayPath.addQuadCurve(to: CGPoint(x: greenPt.x - fwHalfW * 0.85, y: greenPt.y + h * 0.05),
                                     control: CGPoint(x: midX - fwHalfW * 1.15, y: midY))
            fairwayPath.addLine(to: CGPoint(x: greenPt.x + fwHalfW * 0.85, y: greenPt.y + h * 0.05))
            fairwayPath.addQuadCurve(to: CGPoint(x: teePt.x + fwHalfW * 0.65, y: teePt.y - h * 0.04),
                                     control: CGPoint(x: midX + fwHalfW * 1.15, y: midY))
            fairwayPath.closeSubpath()
            ctx.fill(fairwayPath, with: .color(PlayHUDPalette.fairway))
            ctx.stroke(fairwayPath, with: .color(Color.white.opacity(0.28)), lineWidth: 1)

            // Subtle mowing stripes inside fairway
            ctx.drawLayer { layer in
                layer.clip(to: fairwayPath)
                let stripeH: CGFloat = 18
                var y = greenPt.y
                var idx = 0
                while y < teePt.y {
                    if idx % 2 == 0 {
                        layer.fill(Path(CGRect(x: 0, y: y, width: w, height: stripeH)), with: .color(PlayHUDPalette.fairwayStripe.opacity(0.45)))
                    }
                    y += stripeH
                    idx += 1
                }
            }

            // 6. Optional water pond on water-themed holes (e.g. every 4th hole)
            if holeNumber % 4 == 0 {
                let waterRect = CGRect(x: w * 0.62, y: h * 0.44, width: w * 0.24, height: h * 0.14)
                ctx.fill(Path(ellipseIn: waterRect), with: .color(PlayHUDPalette.water))
                ctx.stroke(Path(ellipseIn: waterRect), with: .color(Color(red: 0.45, green: 0.75, blue: 1.0).opacity(0.7)), lineWidth: 1.2)
            }

            // 7. Tree canopy clusters framing left and right edges
            let treeCenters: [(CGFloat, CGFloat, CGFloat)] = [
                (0.08, 0.22, 0.085), (0.12, 0.36, 0.075), (0.07, 0.56, 0.09), (0.11, 0.72, 0.08),
                (0.89, 0.28, 0.09), (0.85, 0.44, 0.08), (0.91, 0.62, 0.085), (0.84, 0.77, 0.075),
                (0.30, 0.12, 0.07), (0.72, 0.14, 0.08),
            ]
            for (tx, ty, tr) in treeCenters {
                let r = min(w, h) * tr
                let rect = CGRect(x: w * tx - r, y: h * ty - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(PlayHUDPalette.treeCanopy.opacity(0.78)))
            }

            // 8. Greenside & fairway bunkers
            let bunkers: [CGRect] = [
                CGRect(x: greenPt.x - w * 0.135, y: greenPt.y + h * 0.005, width: w * 0.075, height: h * 0.032),
                CGRect(x: greenPt.x + w * 0.068, y: greenPt.y - h * 0.025, width: w * 0.068, height: h * 0.028),
                CGRect(x: midX - w * 0.145 * bendSign, y: midY - h * 0.02, width: w * 0.065, height: h * 0.035),
            ]
            for rect in bunkers {
                let p = Path(ellipseIn: rect)
                ctx.fill(p, with: .color(PlayHUDPalette.bunkerSand))
                ctx.stroke(p, with: .color(PlayHUDPalette.bunkerEdge), lineWidth: 1.2)
            }

            // 9. Yardage arcs around the green (100, 150, 200 yd)
            let axisPixels = abs(teePt.y - greenPt.y)
            let pxPerYard = axisPixels / CGFloat(max(lengthYards, 1))
            for arcYards in [100, 150, 200] where arcYards < lengthYards - 30 {
                let radius = CGFloat(arcYards) * pxPerYard
                var arc = Path()
                arc.addArc(center: greenPt, radius: radius, startAngle: .degrees(62), endAngle: .degrees(118), clockwise: false)
                ctx.stroke(arc, with: .color(Color.white.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }

            // 10. Green collar & putting surface
            let collarRect = CGRect(x: greenPt.x - w * 0.078, y: greenPt.y - h * 0.046, width: w * 0.156, height: h * 0.092)
            ctx.fill(Path(ellipseIn: collarRect), with: .color(PlayHUDPalette.greenCollar))
            let greenRect = CGRect(x: greenPt.x - w * 0.062, y: greenPt.y - h * 0.036, width: w * 0.124, height: h * 0.072)
            ctx.fill(Path(ellipseIn: greenRect), with: .color(PlayHUDPalette.greenSurface))
            ctx.stroke(Path(ellipseIn: greenRect), with: .color(Color.white.opacity(0.55)), lineWidth: 1.4)

            // 11. Tee box rectangle
            let teeRect = CGRect(x: teePt.x - 16, y: teePt.y - 7, width: 32, height: 14)
            ctx.fill(Path(roundedRect: teeRect, cornerRadius: 3), with: .color(PlayHUDPalette.greenSurface))
            ctx.stroke(Path(roundedRect: teeRect, cornerRadius: 3), with: .color(Color.white.opacity(0.6)), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hole \(holeNumber), par \(par), \(lengthYards) yards")
        .accessibilityIdentifier("play.hud.stylizedCanvas")
    }
}

/// Interactive draggable target crosshair and two-segment shot planner overlay sitting directly over the hole map.
struct HoleTargetOverlayView: View {
    let plan: HoleShotPlan
    /// On the live satellite map the tee can sit near the bottom edge, so the drag uses the looser on-screen clamp.
    var looseClamp: Bool = false
    var hasFloatingRightRail: Bool = true
    let onMoveTarget: (NormalizedHolePoint) -> Void

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let teePt = CGPoint(x: w * plan.tee.x, y: h * plan.tee.y)
            let targetPt = CGPoint(x: w * plan.target.x, y: h * plan.target.y)
            let greenPt = CGPoint(x: w * plan.green.x, y: h * plan.green.y)

            let seg1Mid = CGPoint(x: w * plan.teeToTargetMidpoint.x, y: h * plan.teeToTargetMidpoint.y)
            let seg2Mid = CGPoint(x: w * plan.targetToGreenMidpoint.x, y: h * plan.targetToGreenMidpoint.y)

            ZStack {
                // Full-canvas tap & drag hit layer to reposition the target crosshair smoothly
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard w > 1, h > 1 else { return }
                                let nx = Double(value.location.x / w)
                                let ny = Double(value.location.y / h)
                                let point = NormalizedHolePoint(x: nx, y: ny)
                                onMoveTarget(looseClamp ? point.clampedToVisibleCanvas() : point.clampedToPlayableCanvas())
                            }
                    )
                    .accessibilityIdentifier("play.hud.targetDragLayer")

                // White shot-line segments, tee dot, green pin dot, and circular target reticle
                Canvas { ctx, _ in
                    var line = Path()
                    line.move(to: teePt)
                    line.addLine(to: targetPt)
                    line.addLine(to: greenPt)
                    ctx.stroke(line, with: .color(.white.opacity(0.92)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                    // Tee white dot
                    let teeDot = CGRect(x: teePt.x - 5, y: teePt.y - 5, width: 10, height: 10)
                    ctx.fill(Path(ellipseIn: teeDot), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: teeDot), with: .color(PlayHUDPalette.carbon), lineWidth: 1.5)

                    // Green pin white dot
                    let pinDot = CGRect(x: greenPt.x - 4.5, y: greenPt.y - 4.5, width: 9, height: 9)
                    ctx.fill(Path(ellipseIn: pinDot), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: pinDot), with: .color(PlayHUDPalette.carbon), lineWidth: 1.5)

                    // Target reticle: crisp white circle + 4 inward ticks + center dot
                    let r: CGFloat = 24
                    let reticleRect = CGRect(x: targetPt.x - r, y: targetPt.y - r, width: r * 2, height: r * 2)
                    ctx.stroke(Path(ellipseIn: reticleRect), with: .color(.white), lineWidth: 1.8)

                    var ticks = Path()
                    let tickLen: CGFloat = 7
                    ticks.move(to: CGPoint(x: targetPt.x, y: targetPt.y - r))
                    ticks.addLine(to: CGPoint(x: targetPt.x, y: targetPt.y - r + tickLen))
                    ticks.move(to: CGPoint(x: targetPt.x, y: targetPt.y + r))
                    ticks.addLine(to: CGPoint(x: targetPt.x, y: targetPt.y + r - tickLen))
                    ticks.move(to: CGPoint(x: targetPt.x - r, y: targetPt.y))
                    ticks.addLine(to: CGPoint(x: targetPt.x - r + tickLen, y: targetPt.y))
                    ticks.move(to: CGPoint(x: targetPt.x + r, y: targetPt.y))
                    ticks.addLine(to: CGPoint(x: targetPt.x + r - tickLen, y: targetPt.y))
                    ctx.stroke(ticks, with: .color(.white), lineWidth: 1.6)

                    let centerDot = CGRect(x: targetPt.x - 3.5, y: targetPt.y - 3.5, width: 7, height: 7)
                    ctx.fill(Path(ellipseIn: centerDot), with: .color(.white))
                }
                .allowsHitTesting(false)

                // Target → Green callout pill (upper-left of segment so it stays clear of right rail)
                approachCallout
                    .position(PlayHUDCalloutLayout.approachCenter(plan: plan, size: proxy.size))
                    .allowsHitTesting(false)

                // Tee → Target callout pill (dark raw badge + white Plays Like pill)
                teeShotCallout
                    .position(PlayHUDCalloutLayout.teeShotCenter(plan: plan, size: proxy.size, hasFloatingRightRail: hasFloatingRightRail))
                    .allowsHitTesting(false)
            }
        }
    }

    private var approachCallout: some View {
        VStack(alignment: .leading, spacing: 1) {
            if plan.showsPlaysLike {
                Text("Plays Like")
                    .font(YardageBook.text(.caption2, weight: .medium))
                    .foregroundStyle(YardageBook.quietInk)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                let displayYards = plan.showsPlaysLike
                    ? (plan.targetToGreenPlaysLikeYards ?? plan.targetToGreenRawYards)
                    : plan.targetToGreenRawYards
                Text("\(displayYards)y")
                    .font(YardageBook.text(.title3, weight: .bold).monospacedDigit())
                    .foregroundStyle(YardageBook.ink)
                if plan.showsPlaysLike, let club = plan.recommendedClubShortCode {
                    Text(club)
                        .font(YardageBook.text(.headline, weight: .bold))
                        .foregroundStyle(YardageBook.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(PlayHUDPalette.cardWhite, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(YardageBook.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("play.hud.approachCallout")
    }

    private var teeShotCallout: some View {
        HStack(spacing: 0) {
            Text("\(plan.teeToTargetRawYards)y")
                .font(YardageBook.text(.subheadline, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(PlayHUDPalette.carbon, in: Circle())
                .overlay(Circle().stroke(PlayHUDPalette.carbonBorder, lineWidth: 1))
                .zIndex(1)

            if plan.showsPlaysLike, let playsLike = plan.teeToTargetPlaysLikeYards {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Plays Like")
                        .font(YardageBook.text(.caption2, weight: .medium))
                        .foregroundStyle(YardageBook.quietInk)
                    Text("\(playsLike)y")
                        .font(YardageBook.text(.headline, weight: .bold).monospacedDigit())
                        .foregroundStyle(YardageBook.ink)
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .padding(.vertical, 7)
                .background(PlayHUDPalette.cardWhite, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(YardageBook.hairline, lineWidth: 1))
                .offset(x: -10)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("play.hud.teeShotCallout")
    }
}

/// Stylized vector green contour heatmap preview for the right-rail "Green Maps" card.
struct GreenContourPreviewGraphic: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            var blob = Path()
            blob.move(to: CGPoint(x: w * 0.52, y: h * 0.08))
            blob.addCurve(to: CGPoint(x: w * 0.84, y: h * 0.58),
                          control1: CGPoint(x: w * 0.82, y: h * 0.12),
                          control2: CGPoint(x: w * 0.88, y: h * 0.34))
            blob.addCurve(to: CGPoint(x: w * 0.44, y: h * 0.92),
                          control1: CGPoint(x: w * 0.80, y: h * 0.84),
                          control2: CGPoint(x: w * 0.64, y: h * 0.94))
            blob.addCurve(to: CGPoint(x: w * 0.18, y: h * 0.54),
                          control1: CGPoint(x: w * 0.22, y: h * 0.90),
                          control2: CGPoint(x: w * 0.14, y: h * 0.72))
            blob.addCurve(to: CGPoint(x: w * 0.52, y: h * 0.08),
                          control1: CGPoint(x: w * 0.22, y: h * 0.30),
                          control2: CGPoint(x: w * 0.30, y: h * 0.06))
            blob.closeSubpath()

            let gradient = Gradient(colors: [
                Color(red: 0.85, green: 0.25, blue: 0.20),
                Color(red: 0.92, green: 0.76, blue: 0.22),
                Color(red: 0.30, green: 0.78, blue: 0.40),
                Color(red: 0.18, green: 0.56, blue: 0.86),
            ])
            ctx.fill(blob, with: .linearGradient(gradient, startPoint: CGPoint(x: w * 0.5, y: 0), endPoint: CGPoint(x: w * 0.5, y: h)))
            ctx.stroke(blob, with: .color(.white.opacity(0.65)), lineWidth: 1)

            // Crisp contour elevation lines across the green
            ctx.drawLayer { layer in
                layer.clip(to: blob)
                for frac in [0.30, 0.52, 0.72] as [CGFloat] {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: h * frac))
                    line.addQuadCurve(to: CGPoint(x: w, y: h * (frac + 0.06)), control: CGPoint(x: w * 0.5, y: h * (frac - 0.08)))
                    layer.stroke(line, with: .color(.black.opacity(0.32)), lineWidth: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Where the Play HUD draws its two shot callouts, in the map's own points. Shared by the overlay that draws them
/// and by the satellite map, which keeps its labels out of the same footprints.
enum PlayHUDCalloutLayout {
    /// Generous footprints of the callouts (the approach pill, and the tee-shot circle plus its Plays Like pill).
    static let approachSize = CGSize(width: 136, height: 64)
    static let teeShotSize = CGSize(width: 150, height: 56)
    /// The target reticle is a 24 pt circle; keep this much clear around it.
    static let targetClearRadius: CGFloat = 30

    static func approachCenter(plan: HoleShotPlan, size: CGSize) -> CGPoint {
        let w = size.width, h = size.height
        let mid = CGPoint(x: w * plan.targetToGreenMidpoint.x, y: h * plan.targetToGreenMidpoint.y)
        let preferred = CGPoint(x: min(max(mid.x - 78, 86), max(86, w - 160)),
                                y: min(max(mid.y, 112), max(112, h - 180)))
        let target = CGPoint(x: w * plan.target.x, y: h * plan.target.y)
        let clear = targetClearRadius + 6
        let halfW = approachSize.width / 2, halfH = approachSize.height / 2
        if !rect(center: preferred, size: approachSize).intersects(targetRect(target)) { return preferred }
        // Short segment on a small map (the wide layout): the usual spot lands on the crosshair. Move the pill
        // beside the target, left first, then right, then above or below it.
        let candidates = [
            CGPoint(x: target.x - clear - halfW, y: preferred.y),
            CGPoint(x: target.x + clear + halfW, y: preferred.y),
            CGPoint(x: preferred.x, y: target.y - clear - halfH),
            CGPoint(x: preferred.x, y: target.y + clear + halfH),
        ]
        for c in candidates {
            let clamped = CGPoint(x: min(max(c.x, halfW + 4), max(halfW + 4, w - halfW - 4)),
                                  y: min(max(c.y, halfH + 4), max(halfH + 4, h - halfH - 4)))
            if !rect(center: clamped, size: approachSize).intersects(targetRect(target)) { return clamped }
        }
        return preferred
    }

    static func teeShotCenter(plan: HoleShotPlan, size: CGSize, hasFloatingRightRail: Bool = true) -> CGPoint {
        let w = size.width, h = size.height
        let mid = CGPoint(x: w * plan.teeToTargetMidpoint.x, y: h * plan.teeToTargetMidpoint.y)
        // Compact portrait: the floating right rail (68 pt wide, 10 pt from the edge) must not cover the Plays Like pill.
        // On Duo open and closed, all controls live in the side column off the course.
        let railInset: CGFloat = (hasFloatingRightRail && w < 600) ? 68 + 10 + 6 : 16
        let maxX = max(96, w - railInset - teeShotSize.width / 2)
        return CGPoint(x: min(max(mid.x + 58, 96), maxX),
                       y: min(max(mid.y, 160), max(160, h - 118)))
    }

    static func rect(center: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    static func targetRect(_ target: CGPoint) -> CGRect {
        CGRect(x: target.x - targetClearRadius, y: target.y - targetClearRadius,
               width: targetClearRadius * 2, height: targetClearRadius * 2)
    }

    /// The callouts, target reticle, and (on compact portrait) floating right rail, as areas satellite labels stay out of.
    static func obstacles(plan: HoleShotPlan, size: CGSize, hasFloatingRightRail: Bool = false) -> [SurveyLabelLayout.Rect] {
        let w = size.width, h = size.height
        guard w > 1, h > 1 else { return [] }
        let approach = rect(center: approachCenter(plan: plan, size: size), size: approachSize).insetBy(dx: -3, dy: -3)
        // Duo layouts keep a little more air between the tee-shot Plays Like callout and nearby yardage badges.
        let teeShotPad: CGFloat = hasFloatingRightRail ? -3 : -8
        let teeShot = rect(center: teeShotCenter(plan: plan, size: size, hasFloatingRightRail: hasFloatingRightRail), size: teeShotSize).insetBy(dx: teeShotPad, dy: teeShotPad)
        let target = targetRect(CGPoint(x: w * plan.target.x, y: h * plan.target.y))
        var rects = [approach, teeShot, target]
        if hasFloatingRightRail {
            // Reserve the floating right-rail column (Green Maps, Wind, Zoom/Score/Tools) so yardage arc labels
            // like "250" move clear of it instead of being clipped behind it.
            let railWidth: CGFloat = 86
            let topY: CGFloat = max(80, h * 0.20)
            let railHeight: CGFloat = min(h - topY - 120, max(320, h * 0.56))
            rects.append(CGRect(x: max(0, w - railWidth), y: topY, width: railWidth, height: max(0, railHeight)))
        }
        return rects.map {
            SurveyLabelLayout.Rect(x: Double($0.minX), y: Double($0.minY), width: Double($0.width), height: Double($0.height))
        }
    }
}
