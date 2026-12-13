import SpokaneGolfCore
import SwiftUI

/// Technical ink overlays drawn over one keyframe: the golfer's still (or a plain sheet for the sample swing), a
/// carbon-ink pose, hand path, green address line, red hip-shift arrow, blue wall cue and turn-angle callouts at Top.
/// Everything draws inside this view's own frame, which always sits inside one pane, so nothing crosses the fold.
struct SwingOverlayCanvas: View {
    let frame: SwingPoseFrame?
    let still: SwingKeyframeStill?
    let aspectRatio: Double
    let overlay: SwingOverlayGeometry?
    let phase: SwingKeyframePhase
    let visible: Set<SwingOverlayKind>
    let hipShiftLabel: String?

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(YardageBook.sheet))
            if let still {
                context.draw(Image(decorative: still.image, scale: 1), in: rect)
            } else {
                drawGroundLine(&context, rect)
            }
            guard let frame else { return }
            if visible.contains(.wallLine) { drawWall(&context, rect) }
            if visible.contains(.addressLine) { drawAddressLine(&context, rect) }
            if visible.contains(.handPath) { drawHandPath(&context, rect, frame: frame) }
            if visible.contains(.skeleton) { drawSkeleton(&context, rect, frame: frame) }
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
        let marks = SwingOverlayKind.allCases.filter { visible.contains($0) }.map(\.title).joined(separator: ", ")
        return "\(phase.title) keyframe. Marks shown: \(marks.isEmpty ? "none" : marks)."
    }

    // MARK: Geometry

    private func point(_ p: NormalizedPoint, _ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(p.x) * rect.width, y: rect.minY + CGFloat(p.y) * rect.height)
    }

    /// Ink with a thin paper halo so it stays readable over a photo.
    private func inkStroke(_ context: inout GraphicsContext, _ path: Path, color: Color, width: CGFloat, dash: [CGFloat] = []) {
        if still != nil {
            context.stroke(path, with: .color(YardageBook.sheet.opacity(0.85)),
                           style: StrokeStyle(lineWidth: width + 2, lineCap: .round, lineJoin: .round, dash: dash))
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func label(_ context: inout GraphicsContext, _ text: String, color: Color, at p: CGPoint, anchor: UnitPoint, rect: CGRect) {
        let resolved = context.resolve(Text(text).font(.system(.caption2, weight: .semibold)).foregroundStyle(color))
        let size = resolved.measure(in: rect.size)
        // Keep every label inside the canvas.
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
        let y = rect.minY + rect.height * 0.92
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

    private func drawHandPath(_ context: inout GraphicsContext, _ rect: CGRect, frame: SwingPoseFrame) {
        guard let points = overlay?.handPath, points.count > 1 else { return }
        var path = Path()
        path.move(to: point(points[0], rect))
        for p in points.dropFirst() { path.addLine(to: point(p, rect)) }
        inkStroke(&context, path, color: YardageBook.quietInk, width: 1, dash: [3, 3])
        if let hands = frame.hands {
            let c = point(hands, rect)
            let ring = Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
            context.stroke(ring, with: .color(YardageBook.ink), lineWidth: 1.5)
        }
    }

    private func verticalLine(_ x: Double, _ rect: CGRect) -> Path {
        var path = Path()
        let px = rect.minX + CGFloat(x) * rect.width
        path.move(to: CGPoint(x: px, y: rect.minY + rect.height * 0.22))
        path.addLine(to: CGPoint(x: px, y: rect.minY + rect.height * 0.95))
        return path
    }

    private func drawAddressLine(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let x = overlay?.addressLineX else { return }
        inkStroke(&context, verticalLine(x, rect), color: YardageBook.arrived, width: 1.5)
        let top = CGPoint(x: rect.minX + CGFloat(x) * rect.width + 4, y: rect.minY + rect.height * 0.22)
        label(&context, "ADDRESS LINE", color: YardageBook.arrived, at: top, anchor: .bottomLeading, rect: rect)
    }

    private func drawWall(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let x = overlay?.wallLineX else { return }
        inkStroke(&context, verticalLine(x, rect), color: YardageBook.booked, width: 2, dash: [6, 4])
        let top = CGPoint(x: rect.minX + CGFloat(x) * rect.width - 4, y: rect.minY + rect.height * 0.22)
        label(&context, "WALL", color: YardageBook.booked, at: top, anchor: .bottomTrailing, rect: rect)
    }

    private func drawHipShift(_ context: inout GraphicsContext, _ rect: CGRect) {
        guard let from = overlay?.hipCenterAtAddress, let to = overlay?.hipCenterAtImpact else { return }
        let start = point(NormalizedPoint(x: from.x, y: from.y), rect)
        let end = CGPoint(x: rect.minX + CGFloat(to.x) * rect.width, y: start.y)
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
