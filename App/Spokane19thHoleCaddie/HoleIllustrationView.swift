import SwiftUI
import SpokaneGolfCore

/// Centerline of the illustrated hole in unit coordinates (x right, y down). Tee is the first point, green the last.
/// The shape depends only on par, so it is a generic sketch and never a map of the real hole.
private enum HoleIllustrationGeometry {
    static func centerline(par: Int) -> [CGPoint] {
        switch par {
        case 3:
            return [CGPoint(x: 0.14, y: 0.80), CGPoint(x: 0.50, y: 0.52), CGPoint(x: 0.84, y: 0.28)]
        case 5:
            return [
                CGPoint(x: 0.07, y: 0.82), CGPoint(x: 0.26, y: 0.76), CGPoint(x: 0.44, y: 0.62),
                CGPoint(x: 0.52, y: 0.42), CGPoint(x: 0.68, y: 0.26), CGPoint(x: 0.90, y: 0.22)
            ]
        default:
            return [
                CGPoint(x: 0.09, y: 0.82), CGPoint(x: 0.34, y: 0.72), CGPoint(x: 0.56, y: 0.52),
                CGPoint(x: 0.88, y: 0.28)
            ]
        }
    }

    static func points(par: Int, in rect: CGRect) -> [CGPoint] {
        centerline(par: par).map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
    }
}

/// Fairway outline: the centerline offset to both sides, wider in the middle.
private struct FairwayOutline: Shape {
    let par: Int

    func path(in rect: CGRect) -> Path {
        let pts = HoleIllustrationGeometry.points(par: par, in: rect)
        guard pts.count > 1 else { return Path() }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in pts.indices {
            let before = pts[max(index - 1, 0)]
            let after = pts[min(index + 1, pts.count - 1)]
            let dx = Double(after.x - before.x)
            let dy = Double(after.y - before.y)
            let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
            let t = Double(index) / Double(pts.count - 1)
            let half = 5 + 5 * sin(Double.pi * t)
            let nx = -dy / length * half
            let ny = dx / length * half
            left.append(CGPoint(x: Double(pts[index].x) + nx, y: Double(pts[index].y) + ny))
            right.append(CGPoint(x: Double(pts[index].x) - nx, y: Double(pts[index].y) - ny))
        }
        var path = Path()
        path.move(to: left[0])
        for point in left.dropFirst() { path.addLine(to: point) }
        for point in right.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }
}

private struct TeeMark: Shape {
    let par: Int

    func path(in rect: CGRect) -> Path {
        guard let tee = HoleIllustrationGeometry.points(par: par, in: rect).first else { return Path() }
        return Path(roundedRect: CGRect(x: tee.x - 7, y: tee.y - 4, width: 14, height: 8), cornerRadius: 2)
    }
}

private struct GreenMark: Shape {
    let par: Int

    func path(in rect: CGRect) -> Path {
        guard let green = HoleIllustrationGeometry.points(par: par, in: rect).last else { return Path() }
        return Path(ellipseIn: CGRect(x: green.x - 15, y: green.y - 10, width: 30, height: 20))
    }
}

/// Pin: a pole and a flag, both drawn with lines.
private struct PinFlag: Shape {
    let par: Int

    func path(in rect: CGRect) -> Path {
        guard let green = HoleIllustrationGeometry.points(par: par, in: rect).last else { return Path() }
        var path = Path()
        path.move(to: green)
        path.addLine(to: CGPoint(x: green.x, y: green.y - 26))
        path.addLine(to: CGPoint(x: green.x + 12, y: green.y - 21))
        path.addLine(to: CGPoint(x: green.x, y: green.y - 16))
        return path
    }
}

/// Generic hole sketch in the pane header: tee, fairway, green and pin, with faint contour marks.
/// It is derived from par only and is not a map of the actual hole.
struct HoleIllustrationView: View {
    let par: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                ContourHeaderMark(lineCount: 6)
                    .stroke(YardageBook.booked.opacity(0.28), lineWidth: 1)
                FairwayOutline(par: par)
                    .stroke(YardageBook.ink, lineWidth: 1.5)
                GreenMark(par: par)
                    .stroke(YardageBook.arrived, lineWidth: 1.5)
                TeeMark(par: par)
                    .stroke(YardageBook.ink, lineWidth: 1.5)
                PinFlag(par: par)
                    .stroke(YardageBook.now, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sketch of a par \(par) hole: tee, fairway, green and pin")
            Text("Illustration · not a GPS map · Sample")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }
}
