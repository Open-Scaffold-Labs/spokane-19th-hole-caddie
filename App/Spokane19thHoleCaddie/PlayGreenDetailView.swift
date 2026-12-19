import SwiftUI
import UIKit
import SpokaneGolfCore

/// Green Maps detail for the Play HUD: the surveyed green elevation grid shown as a 3D Green or a flat Green
/// Heatmap, with fall arrows, an editable pin and a Low / Medium / High magnification control. Every slope, arrow
/// and colour comes from the surveyed centimetre grid; when the grid is missing the view says so instead of
/// drawing an invented green.
struct PlayGreenDetailView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case threeD, heatmap
        var id: String { rawValue }
        var title: String { self == .threeD ? "3D Green" : "Heatmap" }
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
    /// True when the view is given a fixed pane size (Duo detail pane) and may switch to a side-by-side layout on short panes.
    let fitsPane: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(holeNumber: Int, green: SyncSurveyGreen?, competitionMode: Bool, pin: Binding<CGPoint?>,
         startInHeatmap: Bool = false, fitsPane: Bool = false, onClose: @escaping () -> Void) {
        self.fitsPane = fitsPane
        self.holeNumber = holeNumber
        self.green = green
        self.competitionMode = competitionMode
        _pin = pin
        self.onClose = onClose
        _mode = State(initialValue: startInHeatmap ? .heatmap : .threeD)
    }

    var body: some View {
        if !fitsPane {
            stackedBody
        } else {
            // Side-by-side only when the pane is genuinely short (iPhone landscape). Tall panes such as the
            // iPad mini stand-in or the open Duo keep the full stacked layout with magnification and attribution.
            GeometryReader { proxy in
                if let green, !competitionMode, proxy.size.height < Self.shortPaneHeight {
                    shortScroll(green)
                } else {
                    ScrollView {
                        stackedBody
                            .padding(.bottom, 8)
                    }
                    .scrollIndicators(.visible)
                }
            }
        }
    }

    /// Below this pane height the stacked layout cannot show the green, magnification and attribution together.
    static let shortPaneHeight: CGFloat = 460

    /// Short layout plus the survey attribution, scrollable so the attribution stays reachable.
    private func shortScroll(_ green: SyncSurveyGreen) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Exactly the pane height, so the attribution below starts past the bottom edge and is never
                    // sliced mid-line; it is reached by scrolling, and the visible scroll indicator shows that.
                    shortLayout(green)
                        .frame(height: proxy.size.height)
                    SurveyAttributionFooter(attribution: green.attribution, cached: green.cached, fetchedAt: green.fetchedAt)
                        .padding(.top, 10)
                }
            }
            .scrollIndicators(.visible)
            // Pinned to the bottom of the pane, outside the ScrollView, so the row gets the pane's real width
            // (a vertical ScrollView proposes no width, which shrank the buttons to their labels).
            .overlay(alignment: .bottomLeading) {
                compactMagnification
                    .padding(.trailing, 18)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity)
                    .background(YardageBook.paper)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.green.detail")
    }

    /// Compact Low / Medium / High magnification for short panes: a full-width row, so each button is about
    /// 70 pt wide and 44 pt tall (well over the 44 pt minimum).
    private var compactMagnification: some View {
        // No visible "Magnification" label beside the buttons: in this ~200 pt pane it left each button about 38 pt
        // wide. Each button's accessibility label still says "Magnification Low / Medium / High".
        HStack(spacing: 2) {
                ForEach(Array(["Low", "Med", "High"].enumerated()), id: \.offset) { index, title in
                    Button(title) { magnification = Double(index) }
                        .font(YardageBook.text(.caption, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(Int(magnification) == index ? YardageBook.sheet : YardageBook.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Int(magnification) == index ? YardageBook.ink : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .accessibilityLabel("Magnification \(["Low", "Medium", "High"][index])")
                        .accessibilityAddTraits(Int(magnification) == index ? .isSelected : [])
                }
            }
            .padding(2)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Magnification")
        .accessibilityIdentifier("play.green.magnification")
    }

    /// Short panes (iPhone landscape): controls on the left, the whole green on the right, no empty gap and no scrolling.
    private func shortLayout(_ green: SyncSurveyGreen) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                holeNumberLabel
                Spacer(minLength: 0)
                modePicker
            }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    heightLegend
                        .fixedSize()
                    Button(editingPin ? "Done" : "Edit Pin") { editingPin.toggle() }
                        .buttonStyle(.yardage(editingPin ? .primary : .secondary))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel(editingPin ? "Done Editing Pin" : "Edit Pin Location")
                        .accessibilityIdentifier("play.green.editPin")
                }
                .frame(width: 96, alignment: .leading)
                greenCanvas(green, fillsPane: true).padding(.trailing, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Room for the magnification row pinned to the bottom of the pane.
            Color.clear.frame(height: 52)
        }
        // Keeps the Heatmap pill outline and the 3D green clear of the control-column border.
        .padding(.trailing, 18)

        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var holeNumberLabel: some View {
        Text("# \(holeNumber)")
            .font(YardageBook.heading(.title3).monospacedDigit())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(YardageBook.ink)
            .accessibilityIdentifier("play.green.hole")
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases) { item in
                Button(item.title) { mode = item }
                    .font(YardageBook.text(.footnote, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(item == mode ? YardageBook.sheet : YardageBook.ink)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(item == mode ? YardageBook.ink : Color.clear, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityLabel(item == .threeD ? "3D Green" : "Green Heatmap")
                    .accessibilityAddTraits(item == mode ? .isSelected : [])
                    .accessibilityIdentifier(item == .threeD ? "play.green.mode.3d" : "play.green.mode.heatmap")
            }
        }
        .padding(3)
        .overlay(Capsule().stroke(YardageBook.hairline, lineWidth: 1))
    }

    private var stackedBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("# \(holeNumber)")
                    .font(YardageBook.heading(.title3).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("play.green.hole")
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(Mode.allCases) { item in
                        Button(item.title) { mode = item }
                            .font(YardageBook.text(.footnote, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(item == mode ? YardageBook.sheet : YardageBook.ink)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(item == mode ? YardageBook.ink : Color.clear, in: Capsule())
                            .buttonStyle(.plain)
                            .accessibilityLabel(item == .threeD ? "3D Green" : "Green Heatmap")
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

    private func greenCanvas(_ green: SyncSurveyGreen, fillsPane: Bool = false) -> some View {
        let model = GreenGridModel(grid: green.grid, outline: green.outline)
        // Short side-by-side panes draw the 3D green larger so it fills its slot.
        let scale = [0.8, 1.0, 1.35][Int(magnification)] * (fillsPane && mode == .threeD ? 1.3 : 1.0)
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
        .modifier(GreenCanvasAspect(ratio: fillsPane ? nil : (mode == .threeD ? 1.38 : 1.0)))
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

    /// Display edge in grid coordinates (column, row): the boundary of the surveyed on-green cells, with only the
    /// one-cell stair steps rounded. It follows the surveyed green shape (lobes, flat edges, notches). Empty when
    /// the grid has no on-green cells.
    let outlineGrid: [CGPoint]

    init(grid: SyncSurveyGreenGrid, outline: SyncSurveyGeometry? = nil) {
        self.grid = grid
        // Follow the surveyed outline itself. Only when the survey has no outline, trace the surveyed cells.
        let surveyed = GreenGridModel.outlineInGrid(outline, grid: grid)
        outlineGrid = surveyed.count >= 3 ? surveyed : GreenGridModel.maskBoundary(grid: grid)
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
        if let smooth = smoothedHeatmapImage() {
            let rect = CGRect(x: l.origin.x, y: l.origin.y,
                              width: l.cell * CGFloat(grid.columns), height: l.cell * CGFloat(grid.rows))
            context.draw(Image(decorative: smooth, scale: 1), in: rect)
        } else {
            for r in 0..<grid.rows {
                for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                    let rect = CGRect(x: l.origin.x + CGFloat(c) * l.cell, y: l.origin.y + CGFloat(r) * l.cell,
                                      width: l.cell + 0.5, height: l.cell + 0.5)
                    context.fill(Path(rect), with: .color(GreenHeightPalette.color(heightT(row: r, column: c))))
                }
            }
        }
        func gp(_ column: Double, _ row: Double) -> CGPoint {
            CGPoint(x: l.origin.x + CGFloat(column) * l.cell, y: l.origin.y + CGFloat(row) * l.cell)
        }
        var contourContext = context
        if let clip = outlinePath({ c, r in gp(c, r) }) { contourContext.clip(to: clip) }
        contourContext.stroke(contourPath(contoursMinor, gp), with: .color(.white.opacity(0.45)), lineWidth: 0.6)
        contourContext.stroke(contourPath(contoursMajor, gp), with: .color(.white.opacity(0.75)), lineWidth: 1.1)
        drawArrows(in: &context) { c, r in gp(c, r) }
    }

    /// Display-only smoothing of the surveyed grid: bilinear heights between cell centres, and a green edge taken
    /// from the interpolated green mask so the outline is not stair-stepped. Heights are never invented outside the
    /// surveyed cells; off-green samples stay transparent.
    func smoothedHeatmapImage(samplesPerCell: Int = 4) -> CGImage? {
        let rows = grid.rows, cols = grid.columns
        guard rows > 0, cols > 0 else { return nil }
        let k = max(1, samplesPerCell)
        let width = cols * k, height = rows * k
        func mask(_ r: Int, _ c: Int) -> Double {
            guard r >= 0, r < rows, c >= 0, c < cols else { return 0 }
            return grid.isGreen(row: r, column: c) ? 1 : 0
        }
        func heightOrNil(_ r: Int, _ c: Int) -> Double? {
            guard r >= 0, r < rows, c >= 0, c < cols, grid.isGreen(row: r, column: c),
                  let h = grid.height(row: r, column: c) else { return nil }
            return Double(h)
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for py in 0..<height {
            let gy = (Double(py) + 0.5) / Double(k) - 0.5
            let r0 = Int(floor(gy)), fy = gy - Double(r0)
            for px in 0..<width {
                let gx = (Double(px) + 0.5) / Double(k) - 0.5
                let c0 = Int(floor(gx)), fx = gx - Double(c0)
                let corners = [(r0, c0, (1 - fx) * (1 - fy)), (r0, c0 + 1, fx * (1 - fy)),
                               (r0 + 1, c0, (1 - fx) * fy), (r0 + 1, c0 + 1, fx * fy)]
                var m = 0.0, hSum = 0.0, hW = 0.0
                for (r, c, wgt) in corners {
                    m += mask(r, c) * wgt
                    if let h = heightOrNil(r, c) { hSum += h * wgt; hW += wgt }
                }
                let inside: Bool
                if outlineGrid.count >= 3 {
                    // Column/row sample position: pixel centre in grid units.
                    inside = Self.contains(outlineGrid, x: (Double(px) + 0.5) / Double(k), y: (Double(py) + 0.5) / Double(k))
                } else {
                    inside = m >= 0.5
                }
                guard inside else { continue }
                var h: Double
                if hW > 0 {
                    h = hSum / hW
                } else if let near = nearestGreenHeight(column: (Double(px) + 0.5) / Double(k), row: (Double(py) + 0.5) / Double(k)) {
                    h = near
                } else { continue }
                let t = maxHeight > minHeight ? (h - minHeight) / (maxHeight - minHeight) : 0.5
                let ui = UIColor(GreenHeightPalette.color(t))
                var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 0
                ui.getRed(&cr, green: &cg, blue: &cb, alpha: &ca)
                let i = (py * width + px) * 4
                pixels[i] = UInt8(max(0, min(255, cr * 255)))
                pixels[i + 1] = UInt8(max(0, min(255, cg * 255)))
                pixels[i + 2] = UInt8(max(0, min(255, cb * 255)))
                pixels[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Joins contour segments into polylines, drops tiny closed loops (single-cell rings that read as pale squares),
    /// and rounds the remaining lines for display. Levels and positions still come from the surveyed grid.
    func contourPath(_ segments: [SurveyGreenAnalytics.ContourSegment], _ map: (Double, Double) -> CGPoint) -> Path {
        struct Key: Hashable { let x: Int; let y: Int }
        func key(_ c: Double, _ r: Double) -> Key { Key(x: Int((c * 1000).rounded()), y: Int((r * 1000).rounded())) }
        var pts: [Key: (Double, Double)] = [:]
        var adj: [Key: [Int]] = [:]
        for (i, s) in segments.enumerated() {
            let a = key(s.fromColumn, s.fromRow), b = key(s.toColumn, s.toRow)
            pts[a] = (s.fromColumn, s.fromRow); pts[b] = (s.toColumn, s.toRow)
            adj[a, default: []].append(i); adj[b, default: []].append(i)
        }
        var used = [Bool](repeating: false, count: segments.count)
        func other(_ i: Int, _ k: Key) -> Key {
            let s = segments[i]
            let a = key(s.fromColumn, s.fromRow)
            return a == k ? key(s.toColumn, s.toRow) : a
        }
        var path = Path()
        let starts = adj.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        // Open chains first (endpoints), then closed loops.
        let ordered = starts.filter { adj[$0]!.count == 1 } + starts.filter { adj[$0]!.count != 1 }
        for start in ordered {
            for first in adj[start]! where !used[first] {
                var chain: [Key] = [start]
                var cur = start, seg = first
                while true {
                    used[seg] = true
                    let nxt = other(seg, cur)
                    chain.append(nxt)
                    cur = nxt
                    guard let candidates = adj[cur], let next = candidates.first(where: { !used[$0] }) else { break }
                    if cur == start { break }
                    seg = next
                }
                let closed = chain.count > 3 && chain.first == chain.last
                var length = 0.0
                for i in 1..<chain.count {
                    let a = pts[chain[i - 1]]!, b = pts[chain[i]]!
                    length += hypot(b.0 - a.0, b.1 - a.1)
                }
                if closed && length < 6 { continue }
                let mapped = chain.map { k -> CGPoint in let p = pts[k]!; return map(p.0, p.1) }
                guard mapped.count >= 2 else { continue }
                if mapped.count == 2 {
                    path.move(to: mapped[0]); path.addLine(to: mapped[1]); continue
                }
                // Midpoint quadratic smoothing.
                if closed {
                    let m0 = CGPoint(x: (mapped[0].x + mapped[1].x) / 2, y: (mapped[0].y + mapped[1].y) / 2)
                    path.move(to: m0)
                    for i in 1..<mapped.count {
                        let cur = mapped[i], nxt = mapped[(i + 1) % (mapped.count - 1)]
                        let mid = CGPoint(x: (cur.x + nxt.x) / 2, y: (cur.y + nxt.y) / 2)
                        path.addQuadCurve(to: mid, control: cur)
                    }
                } else {
                    path.move(to: mapped[0])
                    for i in 1..<(mapped.count - 1) {
                        let cur = mapped[i], nxt = mapped[i + 1]
                        let mid = CGPoint(x: (cur.x + nxt.x) / 2, y: (cur.y + nxt.y) / 2)
                        path.addQuadCurve(to: mid, control: cur)
                    }
                    path.addLine(to: mapped[mapped.count - 1])
                }
            }
        }
        return path
    }

    /// Nearest surveyed on-green height to a grid position, used only to colour the thin strip between the
    /// raster mask edge and the surveyed outline. No new heights are created.
    private func nearestGreenHeight(column: Double, row: Double) -> Double? {
        var best: Double?, bestD = Double.greatestFiniteMagnitude
        for r in 0..<grid.rows {
            for c in 0..<grid.columns where grid.isGreen(row: r, column: c) {
                guard let h = grid.height(row: r, column: c) else { continue }
                let d = pow(Double(c) + 0.5 - column, 2) + pow(Double(r) + 0.5 - row, 2)
                if d < bestD { bestD = d; best = Double(h) }
            }
        }
        return best
    }

    static func contains(_ poly: [CGPoint], x: Double, y: Double) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let pi = poly[i], pj = poly[j]
            if (Double(pi.y) > y) != (Double(pj.y) > y),
               x < Double(pj.x - pi.x) * (y - Double(pi.y)) / Double(pj.y - pi.y) + Double(pi.x) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Traces the outer boundary of the surveyed on-green cells (cell edges shared with off-green cells), then
    /// rounds the stair steps with two Chaikin passes. Chaikin moves each corner by at most a quarter cell, so the
    /// surveyed shape stays; only the one-cell steps become a smooth curve.
    static func maskBoundary(grid: SyncSurveyGreenGrid) -> [CGPoint] {
        let rows = grid.rows, cols = grid.columns
        func green(_ r: Int, _ c: Int) -> Bool { r >= 0 && r < rows && c >= 0 && c < cols && grid.isGreen(row: r, column: c) }
        struct Key: Hashable { let x: Int; let y: Int }
        var next: [Key: [Key]] = [:]
        for r in 0..<rows {
            for c in 0..<cols where green(r, c) {
                // Directed so the green stays on the left in grid coordinates (y down): consistent winding.
                if !green(r - 1, c) { next[Key(x: c, y: r), default: []].append(Key(x: c + 1, y: r)) }
                if !green(r, c + 1) { next[Key(x: c + 1, y: r), default: []].append(Key(x: c + 1, y: r + 1)) }
                if !green(r + 1, c) { next[Key(x: c + 1, y: r + 1), default: []].append(Key(x: c, y: r + 1)) }
                if !green(r, c - 1) { next[Key(x: c, y: r + 1), default: []].append(Key(x: c, y: r)) }
            }
        }
        var best: [Key] = []
        var visitedStarts = Set<Key>()
        for start in next.keys where !visitedStarts.contains(start) {
            var loop: [Key] = [start]
            var cur = start
            var guardCount = 0
            while guardCount < 100_000 {
                guardCount += 1
                guard var outs = next[cur], !outs.isEmpty else { break }
                let nxt = outs.removeFirst()
                next[cur] = outs
                if nxt == start { break }
                loop.append(nxt)
                cur = nxt
            }
            for k in loop { visitedStarts.insert(k) }
            if loop.count > best.count { best = loop }
        }
        guard best.count >= 4 else { return [] }
        // Drop collinear points so long straight surveyed edges stay straight.
        var pts: [CGPoint] = []
        let n = best.count
        for i in 0..<n {
            let a = best[(i + n - 1) % n], b = best[i], c = best[(i + 1) % n]
            if (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) != 0 { pts.append(CGPoint(x: b.x, y: b.y)) }
        }
        guard pts.count >= 3 else { return [] }
        for _ in 0..<2 {
            var out: [CGPoint] = []
            for i in 0..<pts.count {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                out.append(CGPoint(x: 0.75 * a.x + 0.25 * b.x, y: 0.75 * a.y + 0.25 * b.y))
                out.append(CGPoint(x: 0.25 * a.x + 0.75 * b.x, y: 0.25 * a.y + 0.75 * b.y))
            }
            pts = out
        }
        return pts
    }

    /// Maps the surveyed outline (lng/lat) into grid coordinates using the grid's corner coordinates, then lightly
    /// rounds the corners (one Chaikin pass) so the drawn edge keeps the surveyed shape.
    static func outlineInGrid(_ outline: SyncSurveyGeometry?, grid: SyncSurveyGreenGrid) -> [CGPoint] {
        guard let ring = outline?.polygons.first?.first, ring.count >= 4 else { return [] }
        let c = grid.cornersLngLat
        guard c.nw.count >= 2, c.ne.count >= 2, c.sw.count >= 2 else { return [] }
        let ax = c.ne[0] - c.nw[0], ay = c.ne[1] - c.nw[1]
        let bx = c.sw[0] - c.nw[0], by = c.sw[1] - c.nw[1]
        let det = ax * by - ay * bx
        guard abs(det) > 1e-18 else { return [] }
        var pts: [CGPoint] = ring.map { p in
            let px = p.longitude - c.nw[0], py = p.latitude - c.nw[1]
            let u = (px * by - py * bx) / det, v = (ax * py - ay * px) / det
            return CGPoint(x: u * Double(grid.columns), y: v * Double(grid.rows))
        }
        if let f = pts.first, let l = pts.last, abs(f.x - l.x) < 1e-9, abs(f.y - l.y) < 1e-9 { pts.removeLast() }
        guard pts.count >= 3 else { return [] }
        // No corner rounding: even one Chaikin pass pulled the drawn edge inside the surveyed outline along the
        // top and bottom. The surveyed outline is already a gently angled polygon, so it is drawn as surveyed.
        return pts
    }

    func outlinePath(_ map: (Double, Double) -> CGPoint) -> Path? {
        guard outlineGrid.count >= 3 else { return nil }
        var p = Path()
        p.move(to: map(Double(outlineGrid[0].x), Double(outlineGrid[0].y)))
        for q in outlineGrid.dropFirst() { p.addLine(to: map(Double(q.x), Double(q.y))) }
        p.closeSubpath()
        return p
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
        let unit = min(size.width * 0.96 / spanX, size.height * 0.78 / spanY) * CGFloat(zoom)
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

        if outlineGrid.count >= 3 {
            drawSmoothThreeD(in: &context, l: l, drop: drop)
            return
        }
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
                    // Fill slightly past the shared edge so neighbouring wall pieces meet without hairline gaps,
                    // and leave the wall unstroked so the skirt reads as one smooth side.
                    let side = Color(white: edge == 1 ? 0.72 : 0.82)
                    context.fill(wall, with: .color(side))
                    context.stroke(wall, with: .color(side), lineWidth: 0.8)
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

    /// 3D view clipped to the surveyed outline: the side is one continuous wall dropped from the outline, shaded
    /// smoothly by direction, and the top is the smoothed height colours clipped to the same outline.
    private func drawSmoothThreeD(in context: inout GraphicsContext, l: ThreeDLayout, drop: CGFloat) {
        let n = outlineGrid.count
        func top(_ i: Int) -> CGPoint {
            let q = outlineGrid[(i + n) % n]
            return project(Double(q.x), Double(q.y), rise: cornerRise(column: Double(q.x), row: Double(q.y), l: l), l: l)
        }
        let tops = (0..<n).map { top($0) }
        // Signed area tells the winding so outward normals can be found.
        var area = 0.0
        for i in 0..<n {
            let a = tops[i], b = tops[(i + 1) % n]
            area += Double(a.x * b.y - b.x * a.y)
        }
        for i in 0..<n {
            let a = tops[i], b = tops[(i + 1) % n]
            var nx = Double(b.y - a.y), ny = Double(-b.x + a.x)
            if area < 0 { nx = -nx; ny = -ny }
            let len = max(hypot(nx, ny), 1e-6)
            nx /= len; ny /= len
            guard ny > -0.15 else { continue } // back-facing sides are hidden by the top
            // Light from the front-left: front faces lighter, right faces slightly darker.
            let shade = 0.80 - 0.08 * ny + 0.05 * nx
            let side = Color(white: min(max(shade, 0.66), 0.86))
            var wall = Path()
            wall.move(to: a)
            wall.addLine(to: b)
            wall.addLine(to: CGPoint(x: b.x, y: b.y + drop))
            wall.addLine(to: CGPoint(x: a.x, y: a.y + drop))
            wall.closeSubpath()
            context.fill(wall, with: .color(side))
            context.stroke(wall, with: .color(side), lineWidth: 0.8)
        }

        guard let clip = outlinePath({ c, r in
            self.project(c, r, rise: self.cornerRise(column: c, row: r, l: l), l: l)
        }) else { return }
        var topContext = context
        topContext.clip(to: clip)
        // Surveyed cells carry the colours; the clip trims them to the smooth outline. Cells just outside the
        // raster mask but inside the outline are coloured from the nearest surveyed on-green height.
        for r in -1...grid.rows {
            for c in -1...grid.columns {
                let onMask = grid.isGreen(row: r, column: c)
                let centreInside = Self.contains(outlineGrid, x: Double(c) + 0.5, y: Double(r) + 0.5)
                guard onMask || centreInside else { continue }
                let corners = [(Double(c), Double(r)), (Double(c + 1), Double(r)), (Double(c + 1), Double(r + 1)), (Double(c), Double(r + 1))]
                let pts = corners.map { project($0.0, $0.1, rise: cornerRise(column: $0.0, row: $0.1, l: l), l: l) }
                var quad = Path()
                quad.move(to: pts[0])
                for q in pts.dropFirst() { quad.addLine(to: q) }
                quad.closeSubpath()
                let t: Double
                if onMask {
                    t = heightT(row: r, column: c)
                } else if let h = nearestGreenHeight(column: Double(c) + 0.5, row: Double(r) + 0.5), maxHeight > minHeight {
                    t = (h - minHeight) / (maxHeight - minHeight)
                } else { continue }
                let color = GreenHeightPalette.color(t)
                topContext.fill(quad, with: .color(color))
                topContext.stroke(quad, with: .color(color), lineWidth: 0.6)
            }
        }
        drawArrows(in: &topContext) { c, r in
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

/// Keeps the green canvas at a fixed aspect ratio in stacked layouts; no constraint when it fills a short pane slot.
private struct GreenCanvasAspect: ViewModifier {
    let ratio: CGFloat?
    func body(content: Content) -> some View {
        if let ratio {
            content.aspectRatio(ratio, contentMode: .fit)
        } else {
            content
        }
    }
}
