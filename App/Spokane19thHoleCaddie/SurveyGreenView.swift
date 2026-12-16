import SwiftUI
import SpokaneGolfCore

/// The surveyed green, top down with grid north up: every cell shaded by how hard it breaks, fall arrows where the
/// slope is worth knowing about, and 5/10 cm contours — the same reading as the yardage book's green page.
struct SurveyGreenView: View {
    let green: SyncSurveyGreen

    private struct Layout {
        let slopes: [[SurveyGreenAnalytics.CellSlope?]]
        let contoursMinor: [SurveyGreenAnalytics.ContourSegment]
        let contoursMajor: [SurveyGreenAnalytics.ContourSegment]
        let rows: Int
        let columns: Int
    }

    private var layout: Layout {
        let grid = green.grid
        let levels = SurveyGreenAnalytics.contourLevelsCm(grid: grid)
        return Layout(
            slopes: SurveyGreenAnalytics.slopes(grid: grid),
            contoursMinor: levels.filter { !$0.major }
                .flatMap { SurveyGreenAnalytics.contourSegments(grid: grid, levelCm: $0.level) },
            contoursMajor: levels.filter { $0.major }
                .flatMap { SurveyGreenAnalytics.contourSegments(grid: grid, levelCm: $0.level) },
            rows: grid.rows,
            columns: grid.columns)
    }

    var body: some View {
        let layout = self.layout
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let cellWidth = size.width / CGFloat(layout.columns)
                let cellHeight = size.height / CGFloat(layout.rows)

                // Severity shading: quiet green base, crimson rising with the break. Severity uses the shared ramp.
                for row in 0..<layout.rows {
                    for column in 0..<layout.columns
                    where green.grid.isGreen(row: row, column: column) {
                        let rect = CGRect(x: CGFloat(column) * cellWidth, y: CGFloat(row) * cellHeight,
                                          width: cellWidth + 0.5, height: cellHeight + 0.5)
                        context.fill(Path(rect), with: .color(YardageBook.arrived.opacity(0.16)))
                        if let slope = layout.slopes[row][column] {
                            let t = SurveyGreenAnalytics.severity(magnitudePercent: slope.magnitudePercent)
                            if t > 0.02 {
                                context.fill(Path(rect), with: .color(YardageBook.now.opacity(0.08 + 0.5 * t)))
                            }
                        }
                    }
                }

                func gridPoint(_ column: Double, _ row: Double) -> CGPoint {
                    CGPoint(x: CGFloat(column) * cellWidth, y: CGFloat(row) * cellHeight)
                }
                for segment in layout.contoursMinor {
                    var path = Path()
                    path.move(to: gridPoint(segment.fromColumn, segment.fromRow))
                    path.addLine(to: gridPoint(segment.toColumn, segment.toRow))
                    context.stroke(path, with: .color(YardageBook.ink.opacity(0.22)), lineWidth: 0.5)
                }
                for segment in layout.contoursMajor {
                    var path = Path()
                    path.move(to: gridPoint(segment.fromColumn, segment.fromRow))
                    path.addLine(to: gridPoint(segment.toColumn, segment.toRow))
                    context.stroke(path, with: .color(YardageBook.ink.opacity(0.45)), lineWidth: 1)
                }

                // Fall arrows on a stride, only where the slope actually moves a putt (≥0.8%).
                let stride = 4
                for row in 0..<layout.rows {
                    for column in 0..<layout.columns
                    where row % stride == stride / 2 && column % stride == stride / 2 {
                        guard let slope = layout.slopes[row][column], slope.magnitudePercent >= 0.8 else { continue }
                        // Grid axes: +east is +x, +north is −y on screen.
                        let dx = slope.downEast
                        let dy = -slope.downNorth
                        let length: CGFloat = min(cellWidth, cellHeight) * 0.42
                        let centre = CGPoint(x: (CGFloat(column) + 0.5) * cellWidth, y: (CGFloat(row) + 0.5) * cellHeight)
                        let tip = CGPoint(x: centre.x + CGFloat(dx) * length, y: centre.y + CGFloat(dy) * length)
                        var shaft = Path()
                        shaft.move(to: centre)
                        shaft.addLine(to: tip)
                        context.stroke(shaft, with: .color(YardageBook.ink.opacity(0.55)), lineWidth: 1)
                        let angle = atan2(tip.y - centre.y, tip.x - centre.x)
                        for side: Double in [2.6, -2.6] {
                            var head = Path()
                            head.move(to: tip)
                            head.addLine(to: CGPoint(x: tip.x + 4.5 * cos(angle + side), y: tip.y + 4.5 * sin(angle + side)))
                            context.stroke(head, with: .color(YardageBook.ink.opacity(0.55)), lineWidth: 1)
                        }
                    }
                }
            }
            .aspectRatio(CGFloat(green.grid.columns) * green.grid.cellSizeM.east /
                         (CGFloat(green.grid.rows) * green.grid.cellSizeM.north), contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Surveyed green shaded by slope, with fall arrows and contour lines every five centimetres")
            .accessibilityIdentifier("survey.green")
            Text("Slope severity · arrows show the fall · contours every 5 cm · Grid north up")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }
}
