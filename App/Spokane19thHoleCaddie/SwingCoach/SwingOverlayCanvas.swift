import SpokaneGolfCore
import SwiftUI

/// Technical ink overlays drawn over one keyframe or a playing swing video: the golfer's still (or a plain sheet for
/// the sample swing, or transparent over live video), carbon-ink pose, smooth backswing/downswing hand path with key
/// position markers, down-the-line swing plane line, optional earlier-swing comparison path, green address line, red
/// hip-shift arrow, blue wall cue and turn-angle callouts at Top.
/// Everything draws inside this view's own frame, which always sits inside one pane, so nothing crosses the fold.
struct SwingOverlayCanvas: View {
    let frame: SwingPoseFrame?
    let still: SwingKeyframeStill?
    let aspectRatio: Double
    let overlay: SwingOverlayGeometry?
    let keyframes: SwingKeyframes?
    let phase: SwingKeyframePhase
    let visible: Set<SwingOverlayKind>
    let hipShiftLabel: String?
    var splitHandPathOverride: SwingSplitHandPath? = nil
    var swingPlaneOverride: SwingPlaneLine? = nil
    var comparison: SwingComparisonPath? = nil
    var isOverVideo: Bool = false

    private var needsHalo: Bool { still != nil || isOverVideo }

    private var effectiveSwingPlane: SwingPlaneLine? {
        overlay?.swingPlane ?? swingPlaneOverride
    }

    private var effectiveSplitPath: SwingSplitHandPath? {
        if let splitHandPathOverride { return splitHandPathOverride }
        guard let overlay, let keyframes, !overlay.handPath.isEmpty else { return nil }
        return SwingOverlayMath.splitHandPath(handPath: overlay.handPath, keyframes: keyframes)
    }

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            if !isOverVideo {
                context.fill(Path(rect), with: .color(YardageBook.sheet))
                if let still {
                    context.draw(Image(decorative: still.image, scale: 1), in: rect)
                } else {
                    drawGroundLine(&context, rect)
                }
            }
            guard let frame else { return }
            if visible.contains(.wallLine) { drawWall(&context, rect) }
            if visible.contains(.addressLine) { drawAddressLine(&context, rect) }
            if visible.contains(.swingPlane) { drawSwingPlane(&context, rect) }
            if visible.contains(.handPath) {
                drawHandPath(&context, rect, frame: frame)
            }
            if visible.contains(.skeleton) { drawSkeleton(&context, rect, frame: frame) }
            if visible.contains(.handPath), let comparison {
                drawComparisonHandPath(&context, rect, comparison: comparison)
            }
            if visible.contains(.handPath), let split = effectiveSplitPath {
                drawKeyPositionMarkers(&context, rect, markers: split.markers)
            }
            if visible.contains(.hipShiftArrow), phase == .impact || phase == .finish { drawHipShift(&context, rect) }
            if visible.contains(.turnAngles), phase == .top { drawTurnAngles(&context, rect, frame: frame) }
        }
        .aspectRatio(CGFloat(aspectRatio), contentMode: .fit)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let marks = SwingOverlayKind.allCases.filter { kind in
            guard visible.contains(kind) else { return false }
            if kind == .swingPlane { return effectiveSwingPlane != nil }
            return true
        }.map(\.title).joined(separator: ", ")
        let compareNote = comparison.map { " Comparing with \($0.label)." } ?? ""
        return "\(phase == .impact ? "Return" : phase.title) keyframe. Marks shown: \(marks.isEmpty ? "none" : marks).\(compareNote)"
    }

    // MARK: Geometry

    private func point(_ p: NormalizedPoint, _ rect: CGRect) -> CGPoint {
        let z = sheetZoom
        let x = z.x(CGFloat(p.x))
        let y = z.y(CGFloat(p.y))
        return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }

    /// Uniform zoom applied to the plain-sheet drawing (sample swing, reopened or saved swings without a still) so the
    /// golfer fills the card instead of sitting small in the middle of a 9:16 frame. Never applied over a video still or
    /// live video, where the overlay must stay registered with the picture.
    struct SheetZoom {
        var scale: CGFloat = 1
        var cx: CGFloat = 0.5
        var cy: CGFloat = 0.5
        var shiftX: CGFloat = 0
        var shiftY: CGFloat = 0
        func x(_ v: CGFloat) -> CGFloat { 0.5 + (v - cx) * scale + shiftX }
        func y(_ v: CGFloat) -> CGFloat { 0.5 + (v - cy) * scale + shiftY }
    }

    private var sheetZoom: SheetZoom {
        guard still == nil, !isOverVideo else { return SheetZoom() }
        var xs: [Double] = []
        var ys: [Double] = []
        func add(_ p: NormalizedPoint?) { if let p { xs.append(p.x); ys.append(p.y) } }
        if let frame { for joint in SwingJoint.allCases { add(frame[joint]) } }
        if let overlay {
            overlay.handPath.forEach { add($0) }
        }
        if let split = effectiveSplitPath {
            split.backswing.forEach { add($0) }
            split.downswing.forEach { add($0) }
            split.markers.forEach { add($0.point) }
        }
        if let comparison {
            comparison.backswing.forEach { add($0) }
            comparison.downswing.forEach { add($0) }
            comparison.markers.forEach { add($0.point) }
        }
        if let plane = effectiveSwingPlane {
            add(plane.start); add(plane.through); add(plane.end)
        }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return SheetZoom() }
        // Room around the content for key-position labels, the plane label above the line and the ground line below.
        let left = minX - 0.15, right = maxX + 0.15
        let top = minY - 0.085, bottom = max(maxY, 0.92) + 0.03
        let w = max(0.05, right - left), h = max(0.05, bottom - top)
        let scale = max(1, min(1.7, CGFloat(min(1 / w, 1 / h))))
        guard scale > 1.02 else { return SheetZoom() }
        var z = SheetZoom(scale: scale, cx: CGFloat((left + right) / 2), cy: CGFloat((top + bottom) / 2))
        // Keep the padded content inside the card.
        let zl = z.x(CGFloat(left)), zr = z.x(CGFloat(right))
        if zl < 0.01 { z.shiftX += 0.01 - zl } else if zr > 0.99 { z.shiftX -= zr - 0.99 }
        let zt = z.y(CGFloat(top)), zb = z.y(CGFloat(bottom))
        if zt < 0.01 { z.shiftY += 0.01 - zt } else if zb > 0.99 { z.shiftY -= zb - 0.99 }
        return z
    }

    /// Maps a normalized rect (label pill) with the sheet zoom, keeping the pill's own size.
    private func zoomedRect(_ r: SwingNormalizedRect, _ rect: CGRect) -> CGRect {
        let w = CGFloat(r.width) * rect.width
        let h = CGFloat(r.height) * rect.height
        let c = point(NormalizedPoint(x: r.x + r.width / 2, y: r.y + r.height / 2), rect)
        return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    }

    private func smoothPath(for points: [NormalizedPoint], in rect: CGRect) -> Path {
        let segments = SwingOverlayMath.smoothCurve(through: points)
        var path = Path()
        guard let first = segments.first else { return path }
        path.move(to: point(first.start, rect))
        for seg in segments {
            path.addCurve(
                to: point(seg.end, rect),
                control1: point(seg.control1, rect),
                control2: point(seg.control2, rect)
            )
        }
        return path
    }

    /// Ink with a thin paper halo so it stays readable over a photo or playing video.
    private func inkStroke(
        _ context: inout GraphicsContext,
        _ path: Path,
        color: Color,
        width: CGFloat,
        dash: [CGFloat] = [],
        forceHalo: Bool = false
    ) {
        if needsHalo || forceHalo {
            let haloOpacity: Double = needsHalo ? 0.88 : 0.72
            context.stroke(
                path,
                with: .color(YardageBook.sheet.opacity(haloOpacity)),
                style: StrokeStyle(lineWidth: width + 2.4, lineCap: .round, lineJoin: .round, dash: dash)
            )
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
        )
    }

    private func label(
        _ context: inout GraphicsContext,
        _ text: String,
        color: Color,
        at p: CGPoint,
        anchor: UnitPoint,
        rect: CGRect
    ) {
        let resolved = context.resolve(Text(text).font(.system(.caption2, weight: .semibold)).foregroundStyle(color))
        let size = resolved.measure(in: rect.size)
        var origin = CGPoint(x: p.x - anchor.x * size.width, y: p.y - anchor.y * size.height)
        origin.x = min(max(rect.minX + 4, origin.x), rect.maxX - size.width - 4)
        origin.y = min(max(rect.minY + 4, origin.y), rect.maxY - size.height - 4)
        let box = CGRect(origin: origin, size: size).insetBy(dx: -3, dy: -1)
        context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(YardageBook.sheet.opacity(0.92)))
        context.draw(resolved, in: CGRect(origin: origin, size: size))
    }

    // MARK: Marks

    private func drawGroundLine(_ context: inout GraphicsContext, _ rect: CGRect) {
        var ground = Path()
        let y = rect.minY + rect.height * sheetZoom.y(0.92)
        ground.move(to: CGPoint(x: rect.minX + 12, y: y))
        ground.addLine(to: CGPoint(x: rect.maxX - 12, y: y))
        context.stroke(ground, with: .color(YardageBook.hairline), lineWidth: 1)
    }

    private func drawSkeleton(_ context: inout GraphicsContext, _ rect: CGRect, frame: SwingPoseFrame) {
        var bones = Path()
        for (a, b) in SwingJoint.skeletonBones {
            guard let pa = frame[a], let pb = frame[b] else { continue }
            bones.move(to: point(pa, rect))
            bones.addLine(to: point(pb, rect))
        }
        if let nose = frame.head, let shoulders = frame.shoulderCenter {
            bones.move(to: point(shoulders, rect))
            bones.addLine(to: point(nose, rect))
        }
        inkStroke(&context, bones, color: YardageBook.ink, width: 1.5)
        for joint in SwingJoint.allCases {
            guard let p = frame[joint] else { continue }
            let c = point(p, rect)
            let radius: CGFloat = joint == .nose ? rect.height * 0.022 : 2.5
            let dot = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(YardageBook.sheet))
            context.stroke(dot, with: .color(YardageBook.ink), lineWidth: 1.2)
        }
    }

    private func drawSwingPlane(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let plane = effectiveSwingPlane else { return }
        var line = Path()
        let startPt = point(plane.start, rect)
        let endPt = point(plane.end, rect)
        line.move(to: startPt)
        line.addLine(to: endPt)
        inkStroke(&context, line, color: YardageBook.arrived, width: 1.75, dash: [8, 5])

        let shoulderPt = point(plane.through, rect)
        let ring = Path(ellipseIn: CGRect(x: shoulderPt.x - 3.5, y: shoulderPt.y - 3.5, width: 7, height: 7))
        context.fill(ring, with: .color(YardageBook.sheet))
        context.stroke(ring, with: .color(YardageBook.arrived), lineWidth: 1.4)

        drawPlaneLabel(&context, plane.label, near: endPt, rect: rect)
    }


    /// The plane label ("HANDS-SHOULDERS PLANE") sits above the upper end of the plane line. On a narrow drawing it
    /// wraps onto two lines ("HANDS-SHOULDERS" / "PLANE") instead of running past the card edge, and the whole block
    /// is kept inside the card.
    private func drawPlaneLabel(_ context: inout GraphicsContext, _ text: String, near endPt: CGPoint, rect: CGRect) {
        let inset: CGFloat = 4
        // Room for the text plus the background box padding on both sides.
        let maxWidth = max(10, rect.width - inset * 2 - 8)
        var fontSize: CGFloat = 11
        func measure(_ line: String) -> (GraphicsContext.ResolvedText, CGSize) {
            let resolved = context.resolve(
                Text(line).font(.system(size: fontSize, weight: .semibold)).foregroundStyle(YardageBook.arrived)
            )
            return (resolved, resolved.measure(in: CGSize(width: 1000, height: 200)))
        }
        var parts = [text]
        if measure(text).1.width > maxWidth, let space = text.lastIndex(of: " ") {
            parts = [String(text[..<space]), String(text[text.index(after: space)...])]
        }
        var lines = parts.map(measure)
        // On a very narrow card even "HANDS-SHOULDERS" can be wider than the card; shrink the type until it fits
        // instead of letting the card clip the last letters.
        var guardCount = 0
        while (lines.map(\.1.width).max() ?? 0) > maxWidth, fontSize > 7, guardCount < 8 {
            fontSize -= 0.5
            lines = parts.map(measure)
            guardCount += 1
        }
        let lineHeight = lines.map(\.1.height).max() ?? 0
        let blockWidth = lines.map(\.1.width).max() ?? 0
        let blockHeight = lineHeight * CGFloat(lines.count)
        var x = endPt.x - blockWidth / 2
        x = min(max(rect.minX + inset, x), max(rect.minX + inset, rect.maxX - blockWidth - inset))
        var y = endPt.y - 5 - blockHeight
        y = min(max(rect.minY + inset, y), max(rect.minY + inset, rect.maxY - blockHeight - inset))
        let box = CGRect(x: x, y: y, width: blockWidth, height: blockHeight).insetBy(dx: -3, dy: -1)
        context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(YardageBook.sheet.opacity(0.92)))
        for (index, line) in lines.enumerated() {
            let lx = x + (blockWidth - line.1.width) / 2
            let ly = y + CGFloat(index) * lineHeight
            context.draw(line.0, in: CGRect(x: lx, y: ly, width: line.1.width, height: line.1.height))
        }
    }

    private func drawComparisonHandPath(
        _ context: inout GraphicsContext,
        _ rect: CGRect,
        comparison: SwingComparisonPath
    ) {
        if comparison.backswing.count > 1 {
            let path = smoothPath(for: comparison.backswing, in: rect)
            inkStroke(&context, path, color: YardageBook.now, width: 2.6, dash: [6, 4], forceHalo: true)
        }
        if comparison.downswing.count > 1 {
            let path = smoothPath(for: comparison.downswing, in: rect)
            inkStroke(&context, path, color: YardageBook.now, width: 2.6, dash: [6, 4], forceHalo: true)
        }
        for marker in comparison.markers where marker.phase == .top || marker.phase == .finish {
            let c = point(marker.point, rect)
            let dot = Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
            context.fill(dot, with: .color(YardageBook.sheet))
            let strokeColor = YardageBook.now
            context.stroke(dot, with: .color(strokeColor), lineWidth: 1.2)
        }
    }

    private func drawHandPath(_ context: inout GraphicsContext, _ rect: CGRect, frame: SwingPoseFrame) {
        guard let split = effectiveSplitPath else { return }

        if split.backswing.count > 1 {
            let backPath = smoothPath(for: split.backswing, in: rect)
            inkStroke(&context, backPath, color: YardageBook.booked, width: 2.5, forceHalo: true)
        }
        if split.downswing.count > 1 {
            let downPath = smoothPath(for: split.downswing, in: rect)
            inkStroke(&context, downPath, color: YardageBook.ink, width: 2.5, forceHalo: true)
        }

        if let hands = frame.hands {
            let c = point(hands, rect)
            let ring = Path(ellipseIn: CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11))
            if needsHalo {
                context.stroke(ring, with: .color(YardageBook.sheet.opacity(0.9)), lineWidth: 3.5)
            }
            context.stroke(ring, with: .color(YardageBook.ink), lineWidth: 1.8)
        }
    }

    private func drawKeyPositionMarkers(
        _ context: inout GraphicsContext,
        _ rect: CGRect,
        markers: [SwingPathMarker]
    ) {
        guard !markers.isEmpty, rect.width > 1, rect.height > 1 else { return }

        var resolvedMap: [SwingKeyframePhase: GraphicsContext.ResolvedText] = [:]
        var sizes: [SwingKeyframePhase: NormalizedPoint] = [:]
        for marker in markers {
            let color = markerColor(for: marker.phase)
            let resolved = context.resolve(
                Text(marker.phase == .impact ? "Return" : marker.phase.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
            )
            let measured = resolved.measure(in: rect.size)
            resolvedMap[marker.phase] = resolved
            sizes[marker.phase] = NormalizedPoint(
                x: Double((measured.width + 8) / rect.width),
                y: Double((measured.height + 4) / rect.height)
            )
        }

        let obstacles = SwingOverlayMath.labelObstacles(
            frame: frame,
            split: effectiveSplitPath,
            comparison: comparison,
            plane: visible.contains(.swingPlane) ? effectiveSwingPlane : nil
        )
        let placed = SwingOverlayMath.layoutMarkerLabels(markers: markers, labelSizes: sizes, margin: 0.02, obstacles: obstacles)

        // Lay out every marker first, in card points, so leader ticks can be routed around the other label pills.
        struct MarkerDraw {
            let item: SwingPlacedLabel
            let dot: CGPoint
            let color: Color
            let isSelected: Bool
            let radius: CGFloat
            var box: CGRect
            var leaderEnd: CGPoint?
        }
        var draws: [MarkerDraw] = []
        for item in placed {
            let dotCenter = point(item.anchor, rect)
            let color = markerColor(for: item.phase)
            let isSelected = !isOverVideo && item.phase == phase
            let radius: CGFloat = isSelected ? 4.5 : 3.2

            var box = zoomedRect(item.rect, rect)
            // Keep the pill inside the card after zooming.
            let bx = min(max(rect.minX + 2, box.minX), max(rect.minX + 2, rect.maxX - box.width - 2))
            let by = min(max(rect.minY + 2, box.minY), max(rect.minY + 2, rect.maxY - box.height - 2))
            box = CGRect(x: bx, y: by, width: box.width, height: box.height)
            draws.append(MarkerDraw(item: item, dot: dotCenter, color: color, isSelected: isSelected, radius: radius, box: box))
        }

        let others: (Int) -> [CGRect] = { i in draws.indices.filter { $0 != i }.map { draws[$0].box } }
        for i in draws.indices {
            draws[i].leaderEnd = leaderEnd(from: draws[i].dot, to: draws[i].box, radius: draws[i].radius, avoiding: others(i))
        }
        // Pass 1: leader ticks and marker dots.
        for d in draws {
            if let end = d.leaderEnd {
                var leader = Path()
                leader.move(to: d.dot)
                leader.addLine(to: end)
                inkStroke(&context, leader, color: d.color.opacity(0.65), width: 1)
            }
            let dot = Path(ellipseIn: CGRect(x: d.dot.x - d.radius, y: d.dot.y - d.radius, width: d.radius * 2, height: d.radius * 2))
            context.fill(dot, with: .color(d.isSelected ? d.color : YardageBook.sheet))
            context.stroke(dot, with: .color(d.color), lineWidth: 1.8)
        }

        // Pass 2: label pills on top, so no tick or dot ever paints over a pill.
        for d in draws {
            let box = d.box
            context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(YardageBook.sheet.opacity(0.94)))
            context.stroke(
                Path(roundedRect: box, cornerRadius: 3),
                with: .color(d.isSelected ? d.color : YardageBook.hairline),
                lineWidth: d.isSelected ? 1.2 : 0.8
            )
            if let resolved = resolvedMap[d.item.phase] {
                let textRect = box.insetBy(dx: 4, dy: 2)
                context.draw(resolved, in: textRect)
            }
        }
    }

    /// End of the leader tick from a marker dot to its pill: the nearest pill edge point, unless the straight tick would
    /// cross another pill; then the clear edge point that needs the shortest tick. Nil when the pill sits on its dot.
    private func leaderEnd(from dot: CGPoint, to box: CGRect, radius: CGFloat, avoiding others: [CGRect]) -> CGPoint? {
        let nearest = CGPoint(x: min(max(dot.x, box.minX), box.maxX), y: min(max(dot.y, box.minY), box.maxY))
        guard hypot(nearest.x - dot.x, nearest.y - dot.y) > radius + 2 else { return nil }
        let padded = others.map { $0.insetBy(dx: -1.5, dy: -1.5) }
        func clear(_ end: CGPoint) -> Bool { !padded.contains { segmentHits(dot, end, $0) } }
        if clear(nearest) { return nearest }
        var best: CGPoint?
        var bestLen = CGFloat.infinity
        let steps = 12
        for k in 0...steps {
            let t = CGFloat(k) / CGFloat(steps)
            let x = box.minX + box.width * t
            let y = box.minY + box.height * t
            for c in [CGPoint(x: x, y: box.minY), CGPoint(x: x, y: box.maxY), CGPoint(x: box.minX, y: y), CGPoint(x: box.maxX, y: y)] {
                let len = hypot(c.x - dot.x, c.y - dot.y)
                if len < bestLen && clear(c) {
                    bestLen = len
                    best = c
                }
            }
        }
        return best ?? nearest
    }

    /// Liang-Barsky: true when the segment from a to b touches the rectangle.
    private func segmentHits(_ a: CGPoint, _ b: CGPoint, _ r: CGRect) -> Bool {
        var t0: CGFloat = 0
        var t1: CGFloat = 1
        let dx = b.x - a.x
        let dy = b.y - a.y
        let checks: [(CGFloat, CGFloat)] = [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)]
        for (p, q) in checks {
            if abs(p) < 1e-9 {
                if q < 0 { return false }
            } else {
                let t = q / p
                if p < 0 {
                    if t > t1 { return false }
                    if t > t0 { t0 = t }
                } else {
                    if t < t0 { return false }
                    if t < t1 { t1 = t }
                }
            }
        }
        return true
    }

    private func markerColor(for phase: SwingKeyframePhase) -> Color {
        switch phase {
        case .address, .top: return YardageBook.booked
        case .impact, .finish: return YardageBook.ink
        }
    }

    private func verticalLine(_ x: Double, _ rect: CGRect) -> Path {
        var path = Path()
        let z = sheetZoom
        let px = rect.minX + z.x(CGFloat(x)) * rect.width
        path.move(to: CGPoint(x: px, y: rect.minY + rect.height * z.y(0.22)))
        path.addLine(to: CGPoint(x: px, y: rect.minY + rect.height * z.y(0.95)))
        return path
    }

    private func drawAddressLine(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let x = overlay?.addressLineX else { return }
        inkStroke(&context, verticalLine(x, rect), color: YardageBook.arrived, width: 1.5)
        let top = CGPoint(x: rect.minX + sheetZoom.x(CGFloat(x)) * rect.width + 4, y: rect.minY + rect.height * sheetZoom.y(0.22))
        label(&context, "ADDRESS LINE", color: YardageBook.arrived, at: top, anchor: .bottomLeading, rect: rect)
    }

    private func drawWall(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let x = overlay?.wallLineX else { return }
        inkStroke(&context, verticalLine(x, rect), color: YardageBook.booked, width: 2, dash: [6, 4])
        let top = CGPoint(x: rect.minX + sheetZoom.x(CGFloat(x)) * rect.width - 4, y: rect.minY + rect.height * sheetZoom.y(0.22))
        label(&context, "WALL", color: YardageBook.booked, at: top, anchor: .bottomTrailing, rect: rect)
    }

    private func drawHipShift(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let from = overlay?.hipCenterAtAddress, let to = overlay?.hipCenterAtImpact else { return }
        let start = point(NormalizedPoint(x: from.x, y: from.y), rect)
        let end = CGPoint(x: rect.minX + sheetZoom.x(CGFloat(to.x)) * rect.width, y: start.y)
        guard abs(end.x - start.x) > 2 else { return }
        var arrow = Path()
        arrow.move(to: start)
        arrow.addLine(to: end)
        let direction: CGFloat = end.x > start.x ? 1 : -1
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(x: end.x - direction * 7, y: end.y - 5))
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(x: end.x - direction * 7, y: end.y + 5))
        inkStroke(&context, arrow, color: YardageBook.now, width: 2)
        if let hipShiftLabel {
            label(&context, hipShiftLabel, color: YardageBook.now, at: CGPoint(x: (start.x + end.x) / 2, y: start.y + 8),
                  anchor: .top, rect: rect)
        }
    }

    private func drawTurnAngles(_ context: inout GraphicsContext, _ rect: CGRect, frame: SwingPoseFrame) {
        if let l = frame.leftShoulder, let r = frame.rightShoulder, let degrees = overlay?.shoulderTurnDegrees {
            var line = Path()
            line.move(to: point(l, rect))
            line.addLine(to: point(r, rect))
            inkStroke(&context, line, color: YardageBook.booked, width: 2)
            let anchor = point(NormalizedPoint(x: max(l.x, r.x), y: min(l.y, r.y)), rect)
            label(&context, "Shoulders \(Int(degrees.rounded()))°", color: YardageBook.booked,
                  at: CGPoint(x: anchor.x + 8, y: anchor.y - 6), anchor: .bottomLeading, rect: rect)
        }
        if let l = frame.leftHip, let r = frame.rightHip, let degrees = overlay?.hipTurnDegrees {
            var line = Path()
            line.move(to: point(l, rect))
            line.addLine(to: point(r, rect))
            inkStroke(&context, line, color: YardageBook.booked, width: 2)
            let anchor = point(NormalizedPoint(x: max(l.x, r.x), y: max(l.y, r.y)), rect)
            label(&context, "Hips \(Int(degrees.rounded()))°", color: YardageBook.booked,
                  at: CGPoint(x: anchor.x + 8, y: anchor.y + 6), anchor: .topLeading, rect: rect)
        }
    }
}

/// Compact Yardage Book legend explaining the backswing, downswing, swing plane and optional comparison curves.
struct SwingOverlayLegend: View {
    let showHandPath: Bool
    let showSwingPlane: Bool
    let comparisonLabel: String?
    /// Short date of the earlier swing, used for the compact caption. Falls back to comparisonLabel when nil.
    var comparisonShortLabel: String? = nil
    var onClearComparison: (() -> Void)? = nil

    private var comparisonCaption: String {
        if let comparisonShortLabel { return "Earlier swing · \(comparisonShortLabel)" }
        return "Earlier swing"
    }

    var body: some View {
        if showHandPath || showSwingPlane || comparisonLabel != nil {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { pathLegendItems }
                    VStack(alignment: .leading, spacing: 4) { pathLegendItems }
                }
                if let comparisonLabel {
                    VStack(alignment: .leading, spacing: 2) {
                        legendItem(color: YardageBook.now, dashed: true, text: comparisonCaption)
                        Text("Aligned at Address")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .padding(.leading, 21)
                        if let onClearComparison {
                            Button("Clear comparison", action: onClearComparison)
                                .font(.system(.caption, weight: .semibold))
                                .foregroundStyle(YardageBook.booked)
                                .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                                .contentShape(Rectangle())
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("swing-compare-clear")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Earlier swing \(comparisonLabel), aligned at Address")
                }
            }
            .accessibilityIdentifier("swing-overlay-legend")
        }
    }

    @ViewBuilder private var pathLegendItems: some View {
        if showHandPath {
            legendItem(color: YardageBook.booked, dashed: false, text: "Backswing")
            legendItem(color: YardageBook.ink, dashed: false, text: "Downswing")
        }
        if showSwingPlane {
            legendItem(color: YardageBook.arrived, dashed: true, text: "Hands-shoulders plane")
        }
    }

    private func legendItem(color: Color, dashed: Bool, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Canvas { ctx, size in
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height / 2))
                p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(
                    p,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: dashed ? [4, 3] : [])
                )
            }
            .frame(width: 16, height: 8)
            Text(text)
                .font(YardageBook.caption)
                .typesettingLanguage(Locale.Language(identifier: "zxx"))
                .foregroundStyle(YardageBook.quietInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
