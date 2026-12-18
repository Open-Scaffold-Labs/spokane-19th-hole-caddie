import SwiftUI
import SpokaneGolfCore

/// Green Maps detail for the Play HUD: the surveyed green elevation grid shown as a 3D Green or a flat Green
/// Heatmap, with fall arrows, an editable pin and a Low / Medium / High magnification control. Every slope, arrow
/// and colour comes from the surveyed centimetre grid; when the grid is missing the view says so instead of
/// drawing an invented green.
struct PlayGreenDetailView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case threeD, heatmap
        var id: String { rawValue }
        var title: String { self == .threeD ? "3D Green" : "Green Heatmap" }
    }

    let holeNumber: Int
    let green: SyncSurveyGreen?
    let competitionMode: Bool
    /// Pin position in grid fractions (column 0...1 across, row 0...1 down). Nil means the middle of the green.
    @Binding var pin: CGPoint?
    let onClose: () -> Void

    @State private var mode: Mode
    @State private var magnification: Double = 1
    @State private var editingPin = false

    init(holeNumber: Int, green: SyncSurveyGreen?, competitionMode: Bool, pin: Binding<CGPoint?>,
         startInHeatmap: Bool = false, onClose: @escaping () -> Void) {
        self.holeNumber = holeNumber
        self.green = green
        self.competitionMode = competitionMode
        _pin = pin
        self.onClose = onClose
        _mode = State(initialValue: startInHeatmap ? .heatmap : .threeD)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("# \(holeNumber)")
                    .font(YardageBook.heading(.title3).monospacedDigit())
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("play.green.hole")
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(Mode.allCases) { item in
                        Button(item.title) { mode = item }
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                            .foregroundStyle(item == mode ? YardageBook.sheet : YardageBook.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(item == mode ? YardageBook.ink : Color.clear, in: Capsule())
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item == mode ? .isSelected : [])
                            .accessibilityIdentifier(item == .threeD ? "play.green.mode.3d" : "play.green.mode.heatmap")
                    }
                }
                .padding(3)
                .overlay(Capsule().stroke(YardageBook.hairline, lineWidth: 1))
            }

            if let green, !competitionMode {
                HStack(alignment: .center, spacing: 12) {
                    heightLegend
                    Spacer(minLength: 0)
                    Button(editingPin ? "Done Editing Pin" : "Edit Pin Location") { editingPin.toggle() }
                        .buttonStyle(.yardage(editingPin ? .primary : .secondary))
                        .accessibilityIdentifier("play.green.editPin")
                }
                if editingPin {
                    Text("Drag the pin to today's hole location.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                greenCanvas(green)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 260)
                magnificationControl
                Text(mode == .threeD
                     ? "Surveyed green heights · arrows show the fall · height exaggerated"
                     : "Surveyed green heights · arrows show the fall · contours every 5 cm · grid north up")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                SurveyAttributionFooter(attribution: green.attribution, cached: green.cached, fetchedAt: green.fetchedAt)
            } else {
                unavailable
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.green.detail")
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(competitionMode ? "Green maps are hidden in Competition Mode." : "Surveyed green contours unavailable")
                .font(YardageBook.text(.headline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            Text(competitionMode
                 ? "Flat distances only while Competition Mode is on."
                 : "No surveyed elevation grid is loaded for this green, so no slopes are shown.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("play.green.unavailable")
    }

    private var heightLegend: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text("High")
                Spacer(minLength: 0)
                Text("Low")
            }
            .font(YardageBook.caption)
            .foregroundStyle(YardageBook.quietInk)
            LinearGradient(colors: GreenHeightPalette.ramp.reversed(), startPoint: .top, endPoint: .bottom)
                .frame(width: 10, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Height legend, high to low")
    }

    private var magnificationControl: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Adjust Magnification")
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            Slider(value: $magnification, in: 0...2, step: 1)
                .tint(YardageBook.booked)
                .accessibilityLabel("Adjust magnification")
                .accessibilityValue(["Low", "Medium", "High"][Int(magnification)])
                .accessibilityIdentifier("play.green.magnification")
            HStack {
                Text("Low")
                Spacer()
                Text("Medium")
                Spacer()
                Text("High")
            }
            .font(YardageBook.caption)
            .foregroundStyle(YardageBook.quietInk)
        }
    }

    private func greenCanvas(_ green: SyncSurveyGreen) -> some View {
        let model = GreenGridModel(grid: green.grid)
        let scale = [0.8, 1.0, 1.35][Int(magnification)]
        return GeometryReader { proxy in
            let size = proxy.size
            Canvas { context, _ in
                switch mode {
                case .heatmap:
                    model.drawHeatmap(in: &context, size: size, zoom: scale)
                case .threeD:
                    model.drawThreeD(in: &context, size: size, zoom: scale)
                }
                let pinGrid = pin ?? model.defaultPin
                let p = mode == .heatmap
                    ? model.heatmapPoint(column: pinGrid.x, row: pinGrid.y, size: size, zoom: scale)
                    : model.threeDPoint(column: pinGrid.x, row: pinGrid.y, size: size, zoom: scale)
                var pole = Path()
                pole.move(to: p)
                pole.addLine(to: CGPoint(x: p.x, y: p.y - 26))
                context.stroke(pole, with: .color(YardageBook.ink), lineWidth: 2)
                var flag = Path()
                flag.move(to: CGPoint(x: p.x, y: p.y - 26))
                flag.addLine(to: CGPoint(x: p.x + 14, y: p.y - 21))
                flag.addLine(to: CGPoint(x: p.x, y: p.y - 16))
                flag.closeSubpath()
                context.fill(flag, with: .color(YardageBook.now))
                let dot = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: dot), with: .color(.white))
                context.stroke(Path(ellipseIn: dot), with: .color(YardageBook.ink), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard editingPin else { return }
                        let g = mode == .heatmap
                            ? model.heatmapGrid(at: value.location, size: size, zoom: scale)
                            : model.threeDGrid(at: value.location, size: size, zoom: scale)
                        pin = CGPoint(x: min(max(g.x, 0), 1), y: min(max(g.y, 0), 1))
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mode == .threeD ? "3D Green from the surveyed elevation grid" : "Green Heatmap from the surveyed elevation grid")
            .accessibilityIdentifier(mode == .threeD ? "play.green.3d" : "play.green.heatmap")
        }
        .aspectRatio(mode == .threeD ? 1.25 : 1.0, contentMode: .fit)
    }
}

/// Height colours for the surveyed green: blue low, through green and yellow, to red high.
enum GreenHeightPalette {
    static let ramp: [Color] = [
        Color(red: 0.16, green: 0.36, blue: 0.80),
        Color(red: 0.20, green: 0.66, blue: 0.78),
        Color(red: 0.30, green: 0.72, blue: 0.36),
        Color(red: 0.93, green: 0.80, blue: 0.22),
        Color(red: 0.86, green: 0.30, blue: 0.20),
    ]

    static func color(_ t: Double) -> Color {
        let clamped = min(max(t, 0), 1)
        let scaled = clamped * Double(ramp.count - 1)
        let index = min(Int(scaled), ramp.count - 2)
        let f = scaled - Double(index)
        let a = UIColor(ramp[index]), b = UIColor(ramp[index + 1])
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return Color(red: ar + (br - ar) * f, green: ag + (bg - ag) * f, blue: ab + (bb - ab) * f)
    }
}

/// Pre-computed drawing data for one surveyed green grid.
struct GreenGridModel {
    let grid: SyncSurveyGreenGrid
    let slopes: [[SurveyGreenAnalytics.CellSlope?]]
    let contoursMinor: [SurveyGreenAnalytics.ContourSegment]
    let contoursMajor: [SurveyGreenAnalytics.ContourSegment]
    let minHeight: Double
    let maxHeight: Double
    let defaultPin: CGPoint

    init(grid: SyncSurveyGreenGrid) {
        self.grid = grid
        slopes = SurveyGreenAnalytics.slopes(grid: grid)
        let levels = SurveyGreenAnalytics.contourLevelsCm(grid: grid)
        contoursMinor = levels.filter { !$0.major }.flatMap { SurveyGreenAnalytics.contourSegments(grid: grid, levelCm: $0.level) }
        contoursMajor = levels.filter { $0.major }.flatMap { SurveyGreenAnalytics.contourSegments(grid: grid, levelCm: $0.level) }
        var lo = Double.greatestFiniteMagnitude, hi = -Double.greatestFiniteMagnitude
        var sx = 0.0, sy = 0.0, n = 0.0
        for r in 0..<grid.rows {
            for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                if let h = grid.height(row: r, column: c) { lo = min(lo, Double(h)); hi = max(hi, Double(h)) }
                sx += Double(c) + 0.5; sy += Double(r) + 0.5; n += 1
            }
        }
        minHeight = lo == .greatestFiniteMagnitude ? 0 : lo
        maxHeight = hi == -.greatestFiniteMagnitude ? 1 : hi
        defaultPin = n > 0 ? CGPoint(x: (sx / n) / Double(grid.columns), y: (sy / n) / Double(grid.rows))
                           : CGPoint(x: 0.5, y: 0.5)
    }

    func heightT(row: Int, column: Int) -> Double {
        guard let h = grid.height(row: row, column: column), maxHeight > minHeight else { return 0.5 }
        return (Double(h) - minHeight) / (maxHeight - minHeight)
    }

    // MARK: Heatmap (flat, grid north up)

    private func heatmapLayout(size: CGSize, zoom: Double) -> (cell: CGFloat, origin: CGPoint) {
        let base = min(size.width / CGFloat(grid.columns), size.height / CGFloat(grid.rows)) * 0.92
        let cell = base * CGFloat(zoom)
        let w = cell * CGFloat(grid.columns), h = cell * CGFloat(grid.rows)
        return (cell, CGPoint(x: (size.width - w) / 2, y: (size.height - h) / 2))
    }

    func heatmapPoint(column: CGFloat, row: CGFloat, size: CGSize, zoom: Double) -> CGPoint {
        let l = heatmapLayout(size: size, zoom: zoom)
        return CGPoint(x: l.origin.x + column * CGFloat(grid.columns) * l.cell,
                       y: l.origin.y + row * CGFloat(grid.rows) * l.cell)
    }

    func heatmapGrid(at point: CGPoint, size: CGSize, zoom: Double) -> CGPoint {
        let l = heatmapLayout(size: size, zoom: zoom)
        return CGPoint(x: (point.x - l.origin.x) / (CGFloat(grid.columns) * l.cell),
                       y: (point.y - l.origin.y) / (CGFloat(grid.rows) * l.cell))
    }

    func drawHeatmap(in context: inout GraphicsContext, size: CGSize, zoom: Double) {
        let l = heatmapLayout(size: size, zoom: zoom)
        context.clip(to: Path(CGRect(origin: .zero, size: size)))
        for r in 0..<grid.rows {
            for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                let rect = CGRect(x: l.origin.x + CGFloat(c) * l.cell, y: l.origin.y + CGFloat(r) * l.cell,
                                  width: l.cell + 0.5, height: l.cell + 0.5)
                context.fill(Path(rect), with: .color(GreenHeightPalette.color(heightT(row: r, column: c))))
            }
        }
        func gp(_ column: Double, _ row: Double) -> CGPoint {
            CGPoint(x: l.origin.x + CGFloat(column) * l.cell, y: l.origin.y + CGFloat(row) * l.cell)
        }
        for s in contoursMinor {
            var p = Path(); p.move(to: gp(s.fromColumn, s.fromRow)); p.addLine(to: gp(s.toColumn, s.toRow))
            context.stroke(p, with: .color(.white.opacity(0.45)), lineWidth: 0.6)
        }
        for s in contoursMajor {
            var p = Path(); p.move(to: gp(s.fromColumn, s.fromRow)); p.addLine(to: gp(s.toColumn, s.toRow))
            context.stroke(p, with: .color(.white.opacity(0.75)), lineWidth: 1.1)
        }
        drawArrows(in: &context) { c, r in gp(c, r) }
    }

    // MARK: 3D (oblique view, surveyed heights exaggerated)

    private struct ThreeDLayout {
        let unit: CGFloat
        let originX: CGFloat
        let originY: CGFloat
        let heightScale: CGFloat
    }

    private func threeDLayout(size: CGSize, zoom: Double) -> ThreeDLayout {
        let cols = CGFloat(grid.columns), rows = CGFloat(grid.rows)
        let spanX = (cols + rows) * 0.866
        let spanY = (cols + rows) * 0.5
        let unit = min(size.width * 0.9 / spanX, size.height * 0.6 / spanY) * CGFloat(zoom)
        let reliefCm = CGFloat(max(maxHeight - minHeight, 1))
        // Exaggerate: the full relief is drawn about as tall as 6 cells.
        let heightScale = unit * 6 / (reliefCm / 10)
        let originX = size.width / 2 - (cols - rows) * 0.866 * unit / 2
        let originY = size.height * 0.30
        return ThreeDLayout(unit: unit, originX: originX, originY: originY, heightScale: heightScale)
    }

    private func project(_ column: Double, _ row: Double, rise: CGFloat, l: ThreeDLayout) -> CGPoint {
        CGPoint(x: l.originX + CGFloat(column - row) * 0.866 * l.unit,
                y: l.originY + CGFloat(column + row) * 0.5 * l.unit - rise)
    }

    private func rise(row: Int, column: Int, l: ThreeDLayout) -> CGFloat {
        guard let h = grid.height(row: row, column: column) else { return 0 }
        return CGFloat(Double(h) - minHeight) / 10 * l.heightScale
    }

    /// Height at a grid corner: average of the neighbouring cells that are on the green.
    private func cornerRise(column: Double, row: Double, l: ThreeDLayout) -> CGFloat {
        var total: CGFloat = 0, n: CGFloat = 0
        for (dr, dc) in [(-1, -1), (-1, 0), (0, -1), (0, 0)] {
            let r = Int(row) + dr, c = Int(column) + dc
            if grid.isGreen(row: r, column: c) { total += rise(row: r, column: c, l: l); n += 1 }
        }
        return n > 0 ? total / n : 0
    }

    func threeDPoint(column: CGFloat, row: CGFloat, size: CGSize, zoom: Double) -> CGPoint {
        let l = threeDLayout(size: size, zoom: zoom)
        let c = Double(column) * Double(grid.columns), r = Double(row) * Double(grid.rows)
        return project(c, r, rise: cornerRise(column: c.rounded(), row: r.rounded(), l: l), l: l)
    }

    func threeDGrid(at point: CGPoint, size: CGSize, zoom: Double) -> CGPoint {
        let l = threeDLayout(size: size, zoom: zoom)
        let a = Double((point.x - l.originX) / (0.866 * l.unit))
        let b = Double((point.y - l.originY) / (0.5 * l.unit))
        let c = (a + b) / 2, r = (b - a) / 2
        return CGPoint(x: c / Double(grid.columns), y: r / Double(grid.rows))
    }

    func drawThreeD(in context: inout GraphicsContext, size: CGSize, zoom: Double) {
        let l = threeDLayout(size: size, zoom: zoom)
        context.clip(to: Path(CGRect(origin: .zero, size: size)))
        let drop = l.unit * 2.0 + CGFloat(maxHeight - minHeight) / 10 * l.heightScale

        // Skirt under the green: front-facing edges of green cells that border off-green cells.
        for r in 0..<grid.rows {
            for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                let corners = [(Double(c), Double(r)), (Double(c + 1), Double(r)), (Double(c + 1), Double(r + 1)), (Double(c), Double(r + 1))]
                let neighbours = [(r - 1, c), (r, c + 1), (r + 1, c), (r, c - 1)]
                for edge in [1, 2] {
                    let (nr, nc) = neighbours[edge]
                    guard !grid.isGreen(row: nr, column: nc) else { continue }
                    let a = corners[edge], b = corners[(edge + 1) % 4]
                    let pa = project(a.0, a.1, rise: cornerRise(column: a.0, row: a.1, l: l), l: l)
                    let pb = project(b.0, b.1, rise: cornerRise(column: b.0, row: b.1, l: l), l: l)
                    var wall = Path()
                    wall.move(to: pa)
                    wall.addLine(to: pb)
                    wall.addLine(to: CGPoint(x: pb.x, y: pb.y + drop))
                    wall.addLine(to: CGPoint(x: pa.x, y: pa.y + drop))
                    wall.closeSubpath()
                    context.fill(wall, with: .color(Color(white: edge == 1 ? 0.70 : 0.80)))
                    context.stroke(wall, with: .color(Color(white: 0.55)), lineWidth: 0.5)
                }
            }
        }

        for r in 0..<grid.rows {
            for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                let corners = [(Double(c), Double(r)), (Double(c + 1), Double(r)), (Double(c + 1), Double(r + 1)), (Double(c), Double(r + 1))]
                let pts = corners.map { project($0.0, $0.1, rise: cornerRise(column: $0.0, row: $0.1, l: l), l: l) }
                var quad = Path()
                quad.move(to: pts[0])
                for p in pts.dropFirst() { quad.addLine(to: p) }
                quad.closeSubpath()
                let color = GreenHeightPalette.color(heightT(row: r, column: c))
                context.fill(quad, with: .color(color))
                context.stroke(quad, with: .color(color), lineWidth: 0.6)
            }
        }
        drawArrows(in: &context) { c, r in
            self.project(c, r, rise: self.cornerRise(column: c, row: r, l: l), l: l)
        }
    }

    /// Fall arrows on a stride, only where the surveyed slope moves a putt (at least 0.8 percent).
    private func drawArrows(in context: inout GraphicsContext, point: (Double, Double) -> CGPoint) {
        let stride = 4
        for r in 0..<grid.rows {
            for c in 0..<grid.columns where r % stride == stride / 2 && c % stride == stride / 2 {
                guard grid.isGreen(row: r, column: c), let slope = slopes[r][c], slope.magnitudePercent >= 0.8 else { continue }
                let centre = point(Double(c) + 0.5, Double(r) + 0.5)
                let tip = point(Double(c) + 0.5 + slope.downEast * 1.6, Double(r) + 0.5 - slope.downNorth * 1.6)
                var shaft = Path()
                shaft.move(to: centre)
                shaft.addLine(to: tip)
                context.stroke(shaft, with: .color(.black.opacity(0.75)), lineWidth: 1.4)
                let angle = atan2(tip.y - centre.y, tip.x - centre.x)
                var head = Path()
                head.move(to: tip)
                head.addLine(to: CGPoint(x: tip.x - 6 * cos(angle - 0.45), y: tip.y - 6 * sin(angle - 0.45)))
                head.addLine(to: CGPoint(x: tip.x - 6 * cos(angle + 0.45), y: tip.y - 6 * sin(angle + 0.45)))
                head.closeSubpath()
                context.fill(head, with: .color(.black.opacity(0.8)))
            }
        }
    }
}
