import MapKit
import SwiftUI
import SpokaneGolfCore

/// The realistic hole: Apple satellite imagery turned so the hole plays up the screen and framed tee to green, with
/// the survey's shapes laid over it as translucent outlines, small leader-line labels, yardage arcs to the middle of
/// the green, and lidar height tags. Display only: no gestures, no user location (location stays in planning), and
/// nothing here is tappable, so it can sit anywhere on the Duo without touching the fold band.
struct SurveySatelliteHoleView: View {
    enum Framing { case wholeHole, green }

    let map: SyncSurveyHoleMap
    let elevation: SyncSurveyElevation?
    var framing: Framing = .wholeHole

    // Overlay palette. Bright on purpose: these lines sit on photographs, not on paper.
    private static let greenLine = Color(red: 0.42, green: 1.0, blue: 0.45)
    private static let fairwayLine = Color(red: 0.78, green: 0.95, blue: 0.62)
    private static let waterLine = Color(red: 0.45, green: 0.75, blue: 1.0)

    private struct Layer {
        var fairways: [[CLLocationCoordinate2D]] = []
        var greens: [[CLLocationCoordinate2D]] = []
        var bunkers: [[CLLocationCoordinate2D]] = []
        var water: [[CLLocationCoordinate2D]] = []
        var line: [CLLocationCoordinate2D] = []
        var tee: CLLocationCoordinate2D?
        var greenCenter: CLLocationCoordinate2D?
        var arcs: [(yards: Int, points: [CLLocationCoordinate2D])] = []
        var heights: [(tag: SyncSurveyElevation.Callout, at: CLLocationCoordinate2D)] = []
        var frame: SurveyHoleFrame
        var greenFrame: SurveyHoleFrame
    }

    private var layer: Layer? {
        guard let hole = map.hole, let tee = hole.tee, let center = hole.green?.center else { return nil }
        func rings(_ collection: SyncSurveyFeatureCollection?) -> [[SyncSurveyPoint]] {
            (collection?.features ?? []).flatMap { ($0.geometry?.polygons ?? []).compactMap(\.first) }
        }
        let fairways = rings(map.fairway), greens = rings(map.greenShape)
        let bunkers = rings(map.bunkers), water = rings(map.water)
        let line = hole.centerline ?? [tee, center]
        let frame = SurveyHoleFrame.make(tee: tee, green: center, shapes: fairways + greens + bunkers + line.map { [$0] },
                                         paddingMeters: 22)
        let greenFrame = SurveyHoleFrame.make(tee: tee, green: center, includeTee: false, shapes: greens + bunkers.filter { ring in
            ring.contains { frame.projection.project($0).distance(to: frame.projection.project(center)) < 45 }
        }, paddingMeters: 12)
        var layer = Layer(frame: frame, greenFrame: greenFrame)
        let c = { (p: SyncSurveyPoint) in CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude) }
        layer.fairways = fairways.map { $0.map(c) }
        layer.greens = greens.map { $0.map(c) }
        layer.bunkers = bunkers.map { $0.map(c) }
        layer.water = water.map { $0.map(c) }
        layer.line = line.map(c)
        layer.tee = c(tee)
        layer.greenCenter = c(center)
        let lengthYards = frame.projection.project(center).y / SurveyProjection.metersPerYard
        layer.arcs = [100, 150, 200, 250].filter { Double($0) < lengthYards - 30 }.map { yards in
            (yards, frame.arc(yards: yards, around: center, toward: tee, halfAngleDegrees: 20).map(c))
        }
        if let elevation {
            layer.heights = elevation.callouts().compactMap { tag in
                guard tag.kind != .green else { return (tag, c(center)) }
                return SurveyHoleFrame.point(along: line, meters: Double(tag.yardsFromTee) * SurveyProjection.metersPerYard)
                    .map { (tag, c($0)) }
            }
        }
        return layer
    }

    var body: some View {
        if let layer {
            GeometryReader { proxy in
                Map(position: .constant(.camera(camera(layer, size: proxy.size))), interactionModes: []) {
                    content(layer)
                }
                .mapStyle(.imagery(elevation: .flat))
                .mapControlVisibility(.hidden)
            }
            .aspectRatio(framing == .wholeHole ? 0.62 : 1.25, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier(framing == .wholeHole ? "survey.satellite" : "survey.satelliteGreen")
        }
    }

    /// Fits the framed ground in the view: the map camera's distance is the height above the centre, and at pitch 0
    /// the visible ground height is about distance x 0.46 for MapKit's field of view (measured in the simulator).
    private func camera(_ layer: Layer, size: CGSize) -> MapCamera {
        let frame = framing == .wholeHole ? layer.frame : layer.greenFrame
        let aspect = max(size.width, 1) / max(size.height, 1)
        let groundHeight = max(frame.lengthMeters, frame.widthMeters / aspect)
        let heading = framing == .wholeHole ? frame.headingDegrees : layer.frame.headingDegrees
        return MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: frame.center.latitude, longitude: frame.center.longitude),
                         distance: groundHeight / 0.46, heading: heading, pitch: 0)
    }

    @MapContentBuilder
    private func content(_ layer: Layer) -> some MapContent {
        ForEach(Array(layer.fairways.enumerated()), id: \.offset) { _, ring in
            MapPolygon(coordinates: ring).foregroundStyle(Self.fairwayLine.opacity(0.14))
                .stroke(Self.fairwayLine.opacity(0.85), lineWidth: 1.2)
        }
        ForEach(Array(layer.water.enumerated()), id: \.offset) { _, ring in
            MapPolygon(coordinates: ring).foregroundStyle(Self.waterLine.opacity(0.22))
                .stroke(Self.waterLine, lineWidth: 1.5)
        }
        ForEach(Array(layer.bunkers.enumerated()), id: \.offset) { _, ring in
            MapPolygon(coordinates: ring).foregroundStyle(Color.white.opacity(0.28))
                .stroke(Color.white.opacity(0.95), lineWidth: 1.4)
        }
        ForEach(Array(layer.greens.enumerated()), id: \.offset) { _, ring in
            MapPolygon(coordinates: ring).foregroundStyle(Self.greenLine.opacity(0.26))
                .stroke(Self.greenLine, lineWidth: 2)
        }
        if framing == .wholeHole {
            MapPolyline(coordinates: layer.line)
                .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4, 5]))
            ForEach(Array(layer.arcs.enumerated()), id: \.offset) { _, arc in
                MapPolyline(coordinates: arc.points)
                    .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                if let end = arc.points.last {
                    Annotation("", coordinate: end, anchor: .trailing) { chip("\(arc.yards)") }
                }
            }
            if let tee = layer.tee {
                Annotation("", coordinate: tee, anchor: .top) { chip("TEE") }
            }
            ForEach(Array(layer.heights.enumerated()), id: \.offset) { _, height in
                Annotation("", coordinate: height.at, anchor: height.tag.kind == .green ? .trailing : .leading) {
                    heightTag(height.tag)
                }
            }
        }
        ForEach(Array(layer.greens.prefix(1).enumerated()), id: \.offset) { _, ring in
            if let top = ring.max(by: { layer.frame.projection.project($0.survey).y < layer.frame.projection.project($1.survey).y }) {
                Annotation("", coordinate: top, anchor: .bottom) { leaderLabel("GREEN") }
            }
        }
        ForEach(Array(layer.bunkers.enumerated()), id: \.offset) { index, ring in
            if let edge = ring.max(by: { layer.frame.projection.project($0.survey).x < layer.frame.projection.project($1.survey).x }) {
                Annotation("", coordinate: edge, anchor: .bottomLeading) { leaderLabel("BUNKER \(index + 1)") }
            }
        }
        ForEach(Array(layer.water.enumerated()), id: \.offset) { _, ring in
            if let edge = ring.first {
                Annotation("", coordinate: edge, anchor: .bottomLeading) { leaderLabel("WATER") }
            }
        }
    }

    /// Paper chip with carbon ink: the yardage-book voice, readable on any photograph.
    private func chip(_ text: String) -> some View {
        Text(text)
            .font(YardageBook.text(.caption2, weight: .semibold).monospacedDigit())
            .foregroundStyle(YardageBook.ink)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(YardageBook.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 2))
    }

    /// A thin leader line up from the shape to a small caps label.
    private func leaderLabel(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            chip(text)
            Rectangle().fill(Color.white.opacity(0.9)).frame(width: 1, height: 14)
        }
    }

    private func heightTag(_ tag: SyncSurveyElevation.Callout) -> some View {
        let tint = tag.feetFromTee >= 0 ? YardageBook.arrived : YardageBook.now
        return HStack(spacing: 3) {
            Image(systemName: tag.feetFromTee >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 7))
                .foregroundStyle(tint)
            Text(tag.label)
                .font(YardageBook.text(.caption2, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(YardageBook.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(tint, lineWidth: 1))
        .padding(.horizontal, tag.kind == .green ? 22 : 10)
    }

    private var accessibilityText: String {
        var text = framing == .wholeHole
            ? "Satellite view of the whole hole, tee at the bottom and green at the top, with the fairway, green and hazards outlined"
            : "Satellite close-up of the green with its outline and nearby bunkers"
        if framing == .wholeHole, let net = elevation?.netChangeFt {
            let feet = Int(net.rounded())
            text += feet == 0 ? ". The green is level with the tee" : ". The green is \(abs(feet)) feet \(feet > 0 ? "above" : "below") the tee"
        }
        return text
    }
}

private extension CLLocationCoordinate2D {
    var survey: SyncSurveyPoint { SyncSurveyPoint(latitude: latitude, longitude: longitude) }
}
