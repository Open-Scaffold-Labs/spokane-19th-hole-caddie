import SwiftUI
import SpokaneGolfCore

/// The real hole map from the course survey: fairway, water, bunkers, green surface and centerline, projected and
/// rotated so the tee sits at the bottom and the green straight ahead — the yardage-book convention. Replaces the
/// generic sketch when (and only when) a survey is loaded.
struct SurveyHoleMapView: View {
    let map: SyncSurveyHoleMap

    /// Fairway sage, bunkers sand — kept off the global theme because only survey drawings use them.
    private static let sage = Color(red: 0.69, green: 0.78, blue: 0.70)
    private static let sand = Color(red: 0.93, green: 0.88, blue: 0.75)

    /// Everything the canvas draws, in rotated metres. Built once per map, not once per render pass.
    private struct Layout {
        var fairway: [[SurveyXY]] = []
        var water: [[SurveyXY]] = []
        var bunkers: [[SurveyXY]] = []
        var green: [[SurveyXY]] = []
        var centerline: [SurveyXY] = []
        var tee: SurveyXY?
        var pin: SurveyXY?
        var minX = 0.0
        var maxX = 1.0
        var minY = 0.0
        var maxY = 1.0
        /// Yardage dots: distance from the green in yards, at that point on the centerline.
        var markers: [(yards: Int, at: SurveyXY)] = []
    }

    private var layout: Layout? {
        guard let hole = map.hole, let tee = hole.tee, let greenCenter = hole.green?.center else { return nil }
        let projection = SurveyProjection.teeToGreen(tee: tee, green: greenCenter)
        var layout = Layout()
        layout.fairway = rings(of: map.fairway, projection)
        layout.water = rings(of: map.water, projection)
        layout.bunkers = rings(of: map.bunkers, projection)
        layout.green = rings(of: map.greenShape, projection)
        layout.centerline = (hole.centerline ?? [tee, greenCenter]).map { projection.project($0) }
        layout.tee = projection.project(tee)
        layout.pin = projection.project(greenCenter)

        var points = layout.fairway.flatMap { $0 } + layout.green.flatMap { $0 } + layout.centerline
        if points.isEmpty { points = [projection.project(tee), projection.project(greenCenter)] }
        let pad = 12.0
        layout.minX = (points.map(\.x).min() ?? 0) - pad
        layout.maxX = (points.map(\.x).max() ?? 1) + pad
        layout.minY = (points.map(\.y).min() ?? 0) - pad
        layout.maxY = (points.map(\.y).max() ?? 1) + pad
        layout.markers = yardageMarkers(centerline: layout.centerline)
        return layout
    }

    private func rings(of collection: SyncSurveyFeatureCollection?, _ projection: SurveyProjection) -> [[SurveyXY]] {
        (collection?.features ?? []).flatMap { feature in
            (feature.geometry?.polygons ?? []).compactMap(\.first).map { ring in
                ring.map { projection.project($0) }
            }
        }
    }

    /// 100/150/200-yard dots, walked back from the green along the centerline.
    private func yardageMarkers(centerline: [SurveyXY]) -> [(yards: Int, at: SurveyXY)] {
        guard centerline.count > 1, let pin = centerline.last else { return [] }
        var markers: [(yards: Int, at: SurveyXY)] = []
        var remaining = [200, 150, 100].map { Double($0) * SurveyProjection.metersPerYard }
        var walked = 0.0
        var previous = pin
        for point in centerline.dropLast().reversed() {
            let segment = previous.distance(to: point)
            while let target = remaining.last, walked + segment >= target {
                let t = (target - walked) / segment
                let at = SurveyXY(x: previous.x + (point.x - previous.x) * t,
                                  y: previous.y + (point.y - previous.y) * t)
                markers.append((yards: Int((target / SurveyProjection.metersPerYard).rounded()), at: at))
                remaining.removeLast()
            }
            walked += segment
            previous = point
            if remaining.isEmpty { break }
        }
        return markers.reversed()
    }

    var body: some View {
        if let layout {
            Canvas { context, size in
                let scaleX = size.width / CGFloat(layout.maxX - layout.minX)
                let scaleY = size.height / CGFloat(layout.maxY - layout.minY)
                let scale = min(scaleX, scaleY)
                let offsetX = (size.width - CGFloat(layout.maxX - layout.minX) * scale) / 2
                let offsetY = (size.height - CGFloat(layout.maxY - layout.minY) * scale) / 2
                func point(_ xy: SurveyXY) -> CGPoint {
                    CGPoint(x: offsetX + CGFloat(xy.x - layout.minX) * scale,
                            y: offsetY + CGFloat(layout.maxY - xy.y) * scale)
                }
                func fill(_ ring: [SurveyXY], _ color: Color) {
                    guard let first = ring.first else { return }
                    var path = Path()
                    path.move(to: point(first))
                    for xy in ring.dropFirst() { path.addLine(to: point(xy)) }
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }
                for ring in layout.fairway { fill(ring, Self.sage.opacity(0.55)) }
                for ring in layout.water { fill(ring, YardageBook.booked.opacity(0.5)) }
                for ring in layout.bunkers { fill(ring, Self.sand) }
                for ring in layout.green { fill(ring, YardageBook.arrived.opacity(0.7)) }

                if layout.centerline.count > 1 {
                    var line = Path()
                    line.move(to: point(layout.centerline[0]))
                    for xy in layout.centerline.dropFirst() { line.addLine(to: point(xy)) }
                    context.stroke(line, with: .color(YardageBook.quietInk.opacity(0.7)),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                for marker in layout.markers {
                    let at = point(marker.at)
                    context.fill(Path(ellipseIn: CGRect(x: at.x - 3.5, y: at.y - 3.5, width: 7, height: 7)),
                                 with: .color(YardageBook.sheet))
                    context.stroke(Path(ellipseIn: CGRect(x: at.x - 3.5, y: at.y - 3.5, width: 7, height: 7)),
                                   with: .color(YardageBook.quietInk), lineWidth: 1)
                    context.draw(Text("\(marker.yards)").font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(YardageBook.quietInk), at: CGPoint(x: at.x + 14, y: at.y))
                }
                if let tee = layout.tee {
                    context.fill(Path(roundedRect: CGRect(x: point(tee).x - 7, y: point(tee).y - 4, width: 14, height: 8),
                                        cornerRadius: 2), with: .color(YardageBook.ink))
                }
                if let pin = layout.pin {
                    var flag = Path()
                    flag.move(to: point(pin))
                    flag.addLine(to: CGPoint(x: point(pin).x, y: point(pin).y - 22))
                    flag.addLine(to: CGPoint(x: point(pin).x + 10, y: point(pin).y - 18))
                    flag.addLine(to: CGPoint(x: point(pin).x, y: point(pin).y - 14))
                    context.stroke(flag, with: .color(YardageBook.now),
                                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            .aspectRatio(0.72, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Surveyed map of the hole: tee at the bottom, green at the top, with fairway, hazards and yardage markers")
            .accessibilityIdentifier("survey.map")
        }
    }
}
