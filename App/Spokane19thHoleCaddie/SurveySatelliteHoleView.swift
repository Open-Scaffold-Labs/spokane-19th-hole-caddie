import MapKit
import SwiftUI
import SpokaneGolfCore

// The realistic hole: Apple satellite imagery turned so the hole plays up the screen and framed tee to green, with
// the survey's shapes laid over it as translucent outlines, small leader-line labels placed so they never overlap,
// yardage arcs to the middle of the green, and lidar height tags. Inline it is a still picture with an Expand
// button; the full-screen view adds pinch-to-zoom, pan and a reset. No user location anywhere (location stays in
// planning): no user annotation, no permission request.

/// Everything the map draws for one hole, in survey coordinates, plus the framing math. Built once per hole.
struct SatelliteHoleLayer {
    struct Ring: Identifiable {
        let id: String
        let kind: Kind
        let points: [CLLocationCoordinate2D]
        enum Kind { case fairway, green, bunker, water }
    }

    /// A label to place: its text, what it points at, and its rank (lower places first).
    struct Label {
        enum Style { case feature, height(up: Bool), yardage }
        let id: String
        let text: String
        let anchor: SyncSurveyPoint
        let priority: Int
        let style: Style
    }

    let rings: [Ring]
    let line: [CLLocationCoordinate2D]
    let arcs: [(yards: Int, points: [CLLocationCoordinate2D])]
    let labels: [Label]
    let hole: SurveyHoleFrame
    let green: SurveyHoleFrame
    /// Surveyed tee and middle of the green, so the Play HUD target can sit on the real hole.
    let teePoint: SyncSurveyPoint
    let greenPoint: SyncSurveyPoint
    /// Surveyed centreline from the tee to the green: the line of play the default target sits on.
    let centerlinePoints: [SyncSurveyPoint]
    /// Full-bleed Play HUD: height from the bottom of the map to just above the hole switcher. Nil elsewhere.
    var playHUDBottomBand: Double?
    /// Duo layouts (no floating chrome) draw the dashed tee-to-green line straight through a centred TEE label.
    /// Shift the TEE label this many points to the side of the line so the line never crosses it.
    var teeLabelSideOffset: Double = 0

    init?(map: SyncSurveyHoleMap, elevation: SyncSurveyElevation?) {
        guard let data = map.hole, let tee = data.tee, let center = data.green?.center else { return nil }
        func rings(_ collection: SyncSurveyFeatureCollection?) -> [[SyncSurveyPoint]] {
            (collection?.features ?? []).flatMap { ($0.geometry?.polygons ?? []).compactMap(\.first) }.filter { !$0.isEmpty }
        }
        let fairways = rings(map.fairway), greens = rings(map.greenShape)
        let bunkers = rings(map.bunkers), water = rings(map.water)
        let line = data.centerline ?? [tee, center]
        let hole = SurveyHoleFrame.make(tee: tee, green: center, shapes: fairways + greens + bunkers + line.map { [$0] },
                                        paddingMeters: 22)
        let nearGreen = bunkers.filter { ring in
            ring.contains { hole.projection.project($0).distance(to: hole.projection.project(center)) < 45 }
        }
        self.hole = hole
        self.teePoint = tee
        self.greenPoint = center
        self.centerlinePoints = line
        self.green = SurveyHoleFrame.make(tee: tee, green: center, includeTee: false, shapes: greens + nearGreen,
                                          paddingMeters: 12)
        let c = { (p: SyncSurveyPoint) in CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude) }
        var all: [Ring] = []
        for (i, r) in fairways.enumerated() { all.append(Ring(id: "fairway-\(i)", kind: .fairway, points: r.map(c))) }
        for (i, r) in water.enumerated() { all.append(Ring(id: "water-\(i)", kind: .water, points: r.map(c))) }
        for (i, r) in bunkers.enumerated() { all.append(Ring(id: "bunker-\(i)", kind: .bunker, points: r.map(c))) }
        for (i, r) in greens.enumerated() { all.append(Ring(id: "green-\(i)", kind: .green, points: r.map(c))) }
        self.rings = all
        self.line = line.map(c)
        let lengthYards = hole.projection.project(center).y / SurveyProjection.metersPerYard
        let arcs = [100, 150, 200, 250].filter { Double($0) < lengthYards - 30 }.map { yards in
            (yards: yards, points: hole.arc(yards: yards, around: center, toward: tee, halfAngleDegrees: 20))
        }
        self.arcs = arcs.map { ($0.yards, $0.points.map(c)) }

        // Labels point at the edge of each shape that faces away from the playing line, so leaders fan outward.
        let projection = hole.projection
        func outerEdge(_ ring: [SyncSurveyPoint]) -> SyncSurveyPoint {
            let mid = ring.map { projection.project($0).x }.reduce(0, +) / Double(ring.count)
            return ring.max { a, b in
                let ax = projection.project(a).x, bx = projection.project(b).x
                return mid >= 0 ? ax < bx : ax > bx
            } ?? ring[0]
        }
        var labels: [Label] = []
        if let first = greens.first {
            let top = first.max { projection.project($0).y < projection.project($1).y } ?? center
            labels.append(Label(id: "green", text: "GREEN", anchor: top, priority: 0, style: .feature))
        } else {
            // Coordinate-backed map (no surveyed green outline): the GREEN label sits just past the mapped green centre.
            let c = projection.project(center)
            labels.append(Label(id: "green", text: "GREEN", anchor: projection.unproject(SurveyXY(x: c.x, y: c.y + 14)),
                                priority: 0, style: .feature))
        }
        for tag in elevation?.callouts() ?? [] {
            let at = tag.kind == .green ? center
                : SurveyHoleFrame.point(along: line, meters: Double(tag.yardsFromTee) * SurveyProjection.metersPerYard)
            if let at {
                labels.append(Label(id: "height-\(tag.kind)", text: tag.label, anchor: at, priority: 1,
                                    style: .height(up: tag.feetFromTee >= 0)))
            }
        }
        for (i, ring) in bunkers.enumerated() {
            labels.append(Label(id: "bunker-\(i + 1)", text: "BUNKER \(i + 1)", anchor: outerEdge(ring), priority: 2, style: .feature))
        }
        for (i, ring) in water.enumerated() {
            labels.append(Label(id: "water-\(i + 1)", text: water.count > 1 ? "WATER \(i + 1)" : "WATER",
                                anchor: outerEdge(ring), priority: 2, style: .feature))
        }
        labels.append(Label(id: "tee", text: "TEE", anchor: tee, priority: 3, style: .feature))
        for arc in arcs {
            if let end = arc.points.last {
                labels.append(Label(id: "arc-\(arc.yards)", text: "\(arc.yards)", anchor: end, priority: 4, style: .yardage))
            }
        }
        self.labels = labels
    }

    /// The camera that frames the hole (or the green) in a view of this size. At pitch 0 MapKit shows about
    /// distance x 0.46 of ground top to bottom (measured in the simulator).
    static let groundPerDistance = 0.46

    func camera(_ framing: SurveySatelliteHoleView.Framing, size: CGSize) -> MapCamera {
        let frame = framing == .wholeHole ? hole : green
        let aspect = max(size.width, 1) / max(size.height, 1)
        let ground = max(frame.lengthMeters, frame.widthMeters / aspect)
        let base = MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: frame.center.latitude, longitude: frame.center.longitude),
                             distance: ground / Self.groundPerDistance, heading: hole.headingDegrees, pitch: 0)
        guard framing == .wholeHole, let band = playHUDBottomBand else { return base }
        return playHUDCamera(base: base, size: size, bottomBand: band)
    }

    /// Full-bleed Play HUD framing: the whole hole fits between the top hole-stats bar and the hole switcher, with the
    /// surveyed tee (and room for its TEE label) just above the switcher instead of behind or below it.
    private func playHUDCamera(base: MapCamera, size: CGSize, bottomBand: Double) -> MapCamera {
        let height = Double(size.height)
        guard height > 200 else { return base }
        let topLimit = 92.0
        // Tee dot plus a gap and the TEE chip above the switcher footprint.
        let teeLimit = height - bottomBand - 40
        guard teeLimit - topLimit > 80 else { return base }
        let projection = hole.projection
        let teeY = projection.project(teePoint).y
        // Top of the framed ground (green end plus padding).
        let c0 = projection.project(hole.center)
        let topY = c0.y + hole.lengthMeters / 2
        let span = max(topY - teeY, 1)
        let neededMetersPerPoint = span / (teeLimit - topLimit)
        let baseMetersPerPoint = base.distance * Self.groundPerDistance / height
        let metersPerPoint = max(baseMetersPerPoint, neededMetersPerPoint)
        // Put the tee on its limit; extra room (when width sets the scale) stays above the green.
        let camY = teeY - metersPerPoint * (height / 2 - teeLimit)
        let camX = c0.x
        let center = projection.unproject(SurveyXY(x: camX, y: camY))
        return MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
                         distance: metersPerPoint * height / Self.groundPerDistance,
                         heading: hole.headingDegrees, pitch: 0)
    }

    /// Point on the surveyed centreline a `fraction` of the way along it from the tee (the line of play).
    func centerlinePoint(fraction: Double) -> SyncSurveyPoint? {
        guard centerlinePoints.count > 1 else { return nil }
        let local = SurveyProjection(reference: centerlinePoints[0], rotationRadians: 0)
        var total = 0.0
        for i in 1..<centerlinePoints.count {
            total += local.project(centerlinePoints[i - 1]).distance(to: local.project(centerlinePoints[i]))
        }
        return SurveyHoleFrame.point(along: centerlinePoints, meters: total * min(max(fraction, 0), 1))
    }

    /// Screen placement of every label for a camera centre and scale, avoiding the reserved areas. Pure arithmetic on
    /// the hole's projection (the map turns with the hole, so rotated metres map straight to screen points).
    func placements(center: SyncSurveyPoint, distance: Double, size: CGSize, reserved: [SurveyLabelLayout.Rect],
                    framing: SurveySatelliteHoleView.Framing) -> [(label: Label, placement: SurveyLabelLayout.Placement)] {
        let width = Double(size.width), height = Double(size.height)
        guard width > 1, height > 1 else { return [] }
        let metersPerPoint = distance * Self.groundPerDistance / height
        let c = hole.projection.project(center)
        let wanted = labels.filter { label in
            guard framing == .green else { return true }
            if case .feature = label.style { return label.id != "tee" }
            return false
        }
        let items = wanted.map { label -> SurveyLabelLayout.Item in
            let p = hole.projection.project(label.anchor)
            let estimate = SurveyLabelLayout.estimatedSize(of: label.text)
            var chipWidth = estimate.width
            var centered = false
            switch label.style {
            case .height: chipWidth += 12
            case .yardage: centered = true
            case .feature: break
            }
            var anchorY = height / 2 - (p.y - c.y) / metersPerPoint
            var anchorX = width / 2 + (p.x - c.x) / metersPerPoint
            if label.id == "tee", teeLabelSideOffset != 0 {
                // Place the label wholly beside the line: offset by half its width plus half the line and a gap.
                anchorX += teeLabelSideOffset + (teeLabelSideOffset > 0 ? 1 : -1) * chipWidth / 2
            }
            if label.id == "tee" {
                // On the full-bleed Play HUD the surveyed tee can sit behind the hole switcher near the bottom.
                // Lift the TEE label's anchor to just above the switcher footprint so it is always placed, clear of it.
                for area in reserved where area.width < width - 1 && area.maxY >= height - 1
                    && area.y < height - 40 && anchorY > area.y - 10 {
                    anchorY = area.y - 12
                }
            }
            return SurveyLabelLayout.Item(id: label.id, anchorX: anchorX,
                                          anchorY: anchorY,
                                          width: chipWidth, height: estimate.height, priority: label.priority,
                                          prefersCentered: centered)
        }
        var reserved = reserved
        if playHUDBottomBand != nil, let tee = items.first(where: { $0.id == "tee" }) {
            // The tee-shot callout (the black yardage circle and its Plays Like pill) sits on the shot line just
            // above the tee. Keep the TEE label out of that footprint so the two never touch.
            reserved.append(SurveyLabelLayout.Rect(x: tee.anchorX - 120, y: tee.anchorY - 125, width: 230, height: 118))
        }
        // Keep bunker and water labels off the green itself: reserve the green's screen footprint plus a small margin,
        // so a greenside bunker label never touches the green outline. The GREEN label is placed first and sits just
        // above the green, so it is not affected.
        if let greenRing = rings.first(where: { $0.kind == .green })?.points, greenRing.count >= 3 {
            let pts = greenRing.map { hole.projection.project(SyncSurveyPoint(latitude: $0.latitude, longitude: $0.longitude)) }
            let xs = pts.map { width / 2 + ($0.x - c.x) / metersPerPoint }
            let ys = pts.map { height / 2 - ($0.y - c.y) / metersPerPoint }
            let margin = 12.0
            if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() {
                reserved.append(SurveyLabelLayout.Rect(x: minX - margin, y: minY - margin,
                                                       width: maxX - minX + margin * 2, height: maxY - minY + margin * 2))
            }
        }
        let bounds = SurveyLabelLayout.Rect(x: 4, y: 4, width: width - 8, height: height - 8)
        let byID = Dictionary(uniqueKeysWithValues: wanted.map { ($0.id, $0) })
        return SurveyLabelLayout.place(items, in: bounds, avoiding: reserved, gap: 6).compactMap { placement in
            byID[placement.id].map { ($0, placement) }
        }
    }

    /// Where a survey point lands on screen for the still whole-hole camera of a view this size, as a fraction of
    /// the view (0...1 across, 0...1 down). Nil when the view is too small to place anything.
    func normalizedScreenPoint(of point: SyncSurveyPoint, size: CGSize) -> NormalizedHolePoint? {
        guard size.width > 1, size.height > 1 else { return nil }
        let camera = camera(.wholeHole, size: size)
        let metersPerPoint = camera.distance * Self.groundPerDistance / Double(size.height)
        let c = hole.projection.project(SyncSurveyPoint(latitude: camera.centerCoordinate.latitude,
                                                        longitude: camera.centerCoordinate.longitude))
        let q = hole.projection.project(point)
        let x = Double(size.width) / 2 + (q.x - c.x) / metersPerPoint
        let y = Double(size.height) / 2 - (q.y - c.y) / metersPerPoint
        return NormalizedHolePoint(x: x / Double(size.width), y: y / Double(size.height))
    }

    /// Screen point back to a coordinate, for the same camera.
    func coordinate(x: Double, y: Double, center: SyncSurveyPoint, distance: Double, size: CGSize) -> CLLocationCoordinate2D {
        let metersPerPoint = distance * Self.groundPerDistance / max(Double(size.height), 1)
        let c = hole.projection.project(center)
        let p = hole.projection.unproject(SurveyXY(x: c.x + (x - Double(size.width) / 2) * metersPerPoint,
                                                   y: c.y - (y - Double(size.height) / 2) * metersPerPoint))
        return CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
    }
}

/// The map itself, shared by the inline card and the full-screen view.
struct SatelliteHoleMap: View {
    let layer: SatelliteHoleLayer
    let framing: SurveySatelliteHoleView.Framing
    @Binding var position: MapCameraPosition
    let interactive: Bool
    /// Where the labels are laid out for: the current camera centre and distance, and the view size.
    let labelCenter: SyncSurveyPoint
    let labelDistance: Double
    let size: CGSize
    let reserved: [SurveyLabelLayout.Rect]
    var onCameraEnd: ((MapCamera) -> Void)?
    var showArcs: Bool = true

    // Overlay palette. Bright on purpose: these lines sit on photographs, not on paper.
    static let greenLine = Color(red: 0.42, green: 1.0, blue: 0.45)
    static let fairwayLine = Color(red: 0.78, green: 0.95, blue: 0.62)
    static let waterLine = Color(red: 0.45, green: 0.75, blue: 1.0)

    var body: some View {
        let placed = layer.placements(center: labelCenter, distance: labelDistance, size: size, reserved: reserved, framing: framing)
        Map(position: $position, interactionModes: interactive ? [.pan, .zoom] : []) {
            ForEach(layer.rings) { ring in
                switch ring.kind {
                case .fairway:
                    MapPolygon(coordinates: ring.points).foregroundStyle(Self.fairwayLine.opacity(0.14))
                        .stroke(Self.fairwayLine.opacity(0.85), lineWidth: 1.2)
                case .water:
                    MapPolygon(coordinates: ring.points).foregroundStyle(Self.waterLine.opacity(0.22))
                        .stroke(Self.waterLine, lineWidth: 1.5)
                case .bunker:
                    MapPolygon(coordinates: ring.points).foregroundStyle(Color.white.opacity(0.28))
                        .stroke(Color.white.opacity(0.95), lineWidth: 1.4)
                case .green:
                    MapPolygon(coordinates: ring.points).foregroundStyle(Self.greenLine.opacity(0.26))
                        .stroke(Self.greenLine, lineWidth: 2)
                }
            }
            if framing == .wholeHole {
                MapPolyline(coordinates: layer.line)
                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4, 5]))
                ForEach(Array(showArcs ? layer.arcs.enumerated() : [].enumerated()), id: \.offset) { _, arc in
                    MapPolyline(coordinates: arc.points)
                        .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
            }
            ForEach(placed, id: \.placement.id) { item in
                if item.placement.hasLeader {
                    MapPolyline(coordinates: [
                        CLLocationCoordinate2D(latitude: item.label.anchor.latitude, longitude: item.label.anchor.longitude),
                        leaderEnd(item.placement),
                    ])
                    .stroke(Color.white.opacity(0.9), lineWidth: 1)
                }
                Annotation("", coordinate: layer.coordinate(x: item.placement.rect.midX, y: item.placement.rect.midY,
                                                            center: labelCenter, distance: labelDistance, size: size),
                           anchor: .center) {
                    SatelliteLabelChip(label: item.label)
                }
            }
        }
        .mapStyle(.imagery(elevation: .flat))
        .mapControlVisibility(.hidden)
        .onMapCameraChange(frequency: .onEnd) { context in onCameraEnd?(context.camera) }
    }

    /// The point on the label's edge nearest its anchor, so the leader stops at the chip.
    private func leaderEnd(_ p: SurveyLabelLayout.Placement) -> CLLocationCoordinate2D {
        let x = min(max(p.anchorX, p.rect.x), p.rect.maxX)
        let y = min(max(p.anchorY, p.rect.y), p.rect.maxY)
        return layer.coordinate(x: x, y: y, center: labelCenter, distance: labelDistance, size: size)
    }
}

/// Paper chip with carbon ink: the yardage-book voice, readable on any photograph. Not tappable.
struct SatelliteLabelChip: View {
    let label: SatelliteHoleLayer.Label

    var body: some View {
        HStack(spacing: 3) {
            if case let .height(up) = label.style {
                Image(systemName: up ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(up ? YardageBook.arrived : YardageBook.now)
                    .accessibilityHidden(true)
            }
            Text(label.text)
                .font(YardageBook.text(.caption2, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(YardageBook.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 2))
        .overlay {
            if case let .height(up) = label.style {
                RoundedRectangle(cornerRadius: 2).stroke(up ? YardageBook.arrived : YardageBook.now, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("survey.label.\(label.id)")
    }
}

/// Owns the full-screen satellite presentation. It lives in AppRootView, above the single-pane / two-pane switch,
/// so turning an iPhone sideways (or folding the Duo) — which swaps the tab bar for the sidebar and rebuilds the
/// Play tab — never closes the full-screen map the golfer has open.
@MainActor
@Observable
final class SurveyFullScreenPresenter {
    struct Request: Identifiable {
        let id = UUID()
        let layer: SatelliteHoleLayer
        let title: String
        let attribution: [String]
    }

    var request: Request?

    func open(_ request: Request) { self.request = request }

    func open(map: SyncSurveyHoleMap, elevation: SyncSurveyElevation?, title: String) {
        guard let layer = SatelliteHoleLayer(map: map, elevation: elevation) else { return }
        open(.init(layer: layer, title: title, attribution: map.attribution + (elevation?.attribution ?? [])))
    }
}

/// The inline satellite card: a still picture of the whole hole (or the green) with an Expand button that opens the
/// interactive full-screen view.
struct SurveySatelliteHoleView: View {
    enum Framing { case wholeHole, green }

    let map: SyncSurveyHoleMap
    let elevation: SyncSurveyElevation?
    var framing: Framing = .wholeHole
    var title: String = ""
    var fullBleed: Bool = false
    /// Whether floating top stats and bottom hole-switcher chrome sit on top of the full-bleed map.
    /// False on Duo open/closed where all controls live off the course in the right column and detail pane.
    var floatingChrome: Bool = true
    /// Height of the reserved switcher footprint for a full-bleed map when floatingChrome is true.
    var bottomBand: Double = SurveySatelliteHoleView.playHUDBottomBand
    var showArcs: Bool = true
    /// Areas drawn over the map by the Play HUD (shot callouts, target reticle, floating rail) that labels stay out of.
    var hudObstacles: [SurveyLabelLayout.Rect] = []

    @Environment(SurveyFullScreenPresenter.self) private var fullScreen

    /// Corners MapKit keeps for its logo and legal link, and the Expand button: labels stay out of them.
    static func reservedAreas(size: CGSize, expandButton: Bool, fullBleed: Bool = false,
                              floatingChrome: Bool = true,
                              bottomBand: Double = playHUDBottomBand) -> [SurveyLabelLayout.Rect] {
        let w = Double(size.width), h = Double(size.height)
        var areas = [SurveyLabelLayout.Rect(x: 0, y: h - 32, width: 130, height: 32),
                     SurveyLabelLayout.Rect(x: w - 70, y: h - 26, width: 70, height: 26)]
        if expandButton { areas.append(SurveyLabelLayout.Rect(x: w - 124, y: 0, width: 124, height: 58)) }
        if fullBleed && floatingChrome {
            // Play HUD chrome drawn over the full-bleed map: the top hole-stats bar, and only the footprint of the
            // centred "< Hole N >" switcher at the bottom. A full-width bottom band left the TEE label nowhere to go
            // on Downriver 7, so it was dropped; beside and just above the switcher the label can still be placed.
            areas.append(SurveyLabelLayout.Rect(x: 0, y: 0, width: w, height: 76))
            if bottomBand > 0 {
                let switcherWidth = min(w, playHUDSwitcherWidth)
                let band = min(h, bottomBand)
                areas.append(SurveyLabelLayout.Rect(x: (w - switcherWidth) / 2, y: h - band, width: switcherWidth, height: band))
            }
        }
        return areas
    }

    /// Height from the bottom of the map to just above the Play HUD's hole switcher, compact portrait (the switcher
    /// sits above the 64 pt tab-bar clearance). Only the switcher's own width is reserved.
    static let playHUDBottomBand: Double = 124
    /// Same, for the two-pane layout, where the switcher sits 14 pt above the bottom of the leading pane.
    static let playHUDTwoPaneBottomBand: Double = 66
    /// Width of the "< Hole N >" switcher (48 + ~120 + 48 pt) plus a small margin, centred at the bottom.
    static let playHUDSwitcherWidth: Double = 236

    private static func framed(_ layer: SatelliteHoleLayer, fullBleed: Bool, floatingChrome: Bool, framing: Framing, bottomBand: Double) -> SatelliteHoleLayer {
        var copy = layer
        if fullBleed && floatingChrome && framing == .wholeHole { copy.playHUDBottomBand = bottomBand }
        if fullBleed && !floatingChrome && framing == .wholeHole { copy.teeLabelSideOffset = 14 }
        return copy
    }

    var body: some View {
        if let built = SatelliteHoleLayer(map: map, elevation: elevation) {
            let layer = Self.framed(built, fullBleed: fullBleed, floatingChrome: floatingChrome, framing: framing, bottomBand: bottomBand)
            GeometryReader { proxy in
                let camera = layer.camera(framing, size: proxy.size)
                let center = SyncSurveyPoint(latitude: camera.centerCoordinate.latitude, longitude: camera.centerCoordinate.longitude)
                ZStack(alignment: .topTrailing) {
                    SatelliteHoleMap(layer: layer, framing: framing, position: .constant(.camera(camera)), interactive: false,
                                     labelCenter: center, labelDistance: camera.distance, size: proxy.size,
                                     reserved: Self.reservedAreas(size: proxy.size, expandButton: framing == .wholeHole && !fullBleed,
                                                         fullBleed: fullBleed && framing == .wholeHole,
                                                         floatingChrome: floatingChrome,
                                                         bottomBand: bottomBand) + hudObstacles,
                                     showArcs: showArcs)
                    if framing == .wholeHole && !fullBleed {
                        Button {
                            fullScreen.open(.init(layer: layer, title: title,
                                                  attribution: map.attribution + (elevation?.attribution ?? [])))
                        } label: {
                            Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(YardageBook.text(.footnote, weight: .semibold))
                                .foregroundStyle(YardageBook.ink)
                                .padding(.horizontal, 12)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(YardageBook.hairline))
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityLabel("Expand the satellite map to full screen")
                        .accessibilityIdentifier("survey.expand")
                    }
                }
            }
            .modifier(FullBleedFrameModifier(fullBleed: fullBleed, aspectRatio: framing == .wholeHole ? 0.62 : 1.25))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(framing == .wholeHole ? "survey.satellite" : "survey.satelliteGreen")
        }
    }
}

/// Full-screen interactive satellite hole: pinch to zoom, drag to pan (no rotation, so the hole keeps playing up),
/// Reset to re-frame, Close to leave. On a wide window (the open Duo) the map fills the leading pane and the controls
/// sit in the trailing pane, with the 80 pt centre gutter left empty, so nothing is tappable across the fold.
struct SurveySatelliteFullScreenView: View {
    let layer: SatelliteHoleLayer
    let title: String
    let attribution: [String]

    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition = .automatic
    @State private var labelCenter: SyncSurveyPoint?
    @State private var labelDistance: Double?
    @State private var mapSize: CGSize = .zero

    private static let twoPaneMinimumWidth: CGFloat = 760
    private static let foldGutter: CGFloat = 80

    var body: some View {
        GeometryReader { proxy in
            // Full window width (horizontal safe area ignored) so the gutter sits exactly on the window centre.
            let wide = proxy.size.width >= Self.twoPaneMinimumWidth
            Group {
                if wide {
                    HStack(spacing: 0) {
                        mapArea
                            .frame(width: proxy.size.width / 2 - Self.foldGutter / 2)
                        YardageBook.paper
                            .frame(width: Self.foldGutter)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 16) {
                            header
                            controls
                            Spacer(minLength: 0)
                            footer
                        }
                        .padding(.vertical, 20)
                        .padding(.leading, 20)
                        .padding(.trailing, 20 + proxy.safeAreaInsets.trailing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 10) {
                            header
                            controls
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        mapArea
                        footer
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                    }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        .background(YardageBook.paper.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey.fullscreen")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("The hole · satellite")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
                .accessibilityAddTraits(.isHeader)
            if !title.isEmpty {
                Text(title)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            // The minimum size goes on the label, inside the button, so the button's own accessibility frame (not just
            // an outer wrapper) is at least 46 pt and clears the 44 pt floor even with sub-pixel rounding.
            Button { reset() } label: {
                Text("Reset view").frame(minWidth: 46, minHeight: 46)
            }
                .buttonStyle(.yardage(.secondary))
                .accessibilityIdentifier("survey.fullscreen.reset")
            Button { dismiss() } label: {
                Text("Close").frame(minWidth: 46, minHeight: 46)
            }
                .buttonStyle(.yardage(.primary))
                .accessibilityIdentifier("survey.fullscreen.close")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Pinch to zoom, drag to move. Imagery: Apple Maps.")
            ForEach(attribution, id: \.self) { Text($0) }
        }
        .font(YardageBook.caption)
        .foregroundStyle(YardageBook.quietInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("survey.fullscreen.attribution")
    }

    private var mapArea: some View {
        GeometryReader { proxy in
            let home = layer.camera(.wholeHole, size: proxy.size)
            let center = labelCenter ?? SyncSurveyPoint(latitude: home.centerCoordinate.latitude, longitude: home.centerCoordinate.longitude)
            SatelliteHoleMap(layer: layer, framing: .wholeHole, position: $position, interactive: true,
                             labelCenter: center, labelDistance: labelDistance ?? home.distance, size: proxy.size,
                             reserved: SurveySatelliteHoleView.reservedAreas(size: proxy.size, expandButton: false)) { camera in
                labelCenter = SyncSurveyPoint(latitude: camera.centerCoordinate.latitude, longitude: camera.centerCoordinate.longitude)
                labelDistance = camera.distance
            }
            .onAppear {
                mapSize = proxy.size
                position = .camera(home)
            }
            .onChange(of: proxy.size) { _, size in
                mapSize = size
                reset()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("survey.fullscreen.map")
    }

    private func reset() {
        let home = layer.camera(.wholeHole, size: mapSize)
        position = .camera(home)
        labelCenter = SyncSurveyPoint(latitude: home.centerCoordinate.latitude, longitude: home.centerCoordinate.longitude)
        labelDistance = home.distance
    }
}

private struct FullBleedFrameModifier: ViewModifier {
    let fullBleed: Bool
    let aspectRatio: CGFloat

    func body(content: Content) -> some View {
        if fullBleed {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content
                .aspectRatio(aspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

// MARK: Live interactive Play-screen satellite map

// The Play-screen satellite map, live like Apple Maps: pinch to zoom and drag to pan (no rotation, so the hole keeps
// playing up the screen). The shot planner is anchored to ground coordinates, not screen fractions: the tee dot, green
// pin, white shot line, target reticle and yardage callouts are placed through the map's own projection every time the
// camera moves, so they stay on the same ground while the golfer pans and zooms. Only the reticle's handle takes drags;
// everywhere else the map pans and zooms natively. No user location anywhere.

/// Screen projection of the current camera, reported by MapKit itself, so overlays land exactly where the map draws.
struct PlayMapProjection: Equatable {
    let center: SyncSurveyPoint
    /// Points per metre of ground on screen.
    let pointsPerMeter: Double
    let size: CGSize

    func screenPoint(of point: SyncSurveyPoint, layer: SatelliteHoleLayer) -> CGPoint {
        let proj = layer.hole.projection
        let c = proj.project(center)
        let q = proj.project(point)
        return CGPoint(x: size.width / 2 + CGFloat((q.x - c.x) * pointsPerMeter),
                       y: size.height / 2 - CGFloat((q.y - c.y) * pointsPerMeter))
    }

    func groundPoint(at screen: CGPoint, layer: SatelliteHoleLayer) -> SyncSurveyPoint {
        let proj = layer.hole.projection
        let c = proj.project(center)
        return proj.unproject(SurveyXY(x: c.x + Double(screen.x - size.width / 2) / pointsPerMeter,
                                             y: c.y - Double(screen.y - size.height / 2) / pointsPerMeter))
    }

    func normalized(_ p: CGPoint) -> NormalizedHolePoint {
        NormalizedHolePoint(x: Double(p.x / max(size.width, 1)), y: Double(p.y / max(size.height, 1)))
    }
}

/// Whether the camera has moved away from the hole's home framing enough to offer Recenter.
enum PlayMapRecenterRule {
    static func isAway(home: PlayMapProjection, current: PlayMapProjection, layer: SatelliteHoleLayer) -> Bool {
        guard home.pointsPerMeter > 0, current.pointsPerMeter > 0 else { return false }
        let scaleChange = abs(home.pointsPerMeter / current.pointsPerMeter - 1)
        let proj = layer.hole.projection
        let moved = proj.project(home.center).distance(to: proj.project(current.center))
        return scaleChange > 0.08 || moved > 15
    }
}

struct PlayLiveSatelliteMap: View {
    let map: SyncSurveyHoleMap
    let elevation: SyncSurveyElevation?
    /// Changes with course, hole and tee: the camera and labels reset.
    let holeKey: String
    let floatingChrome: Bool
    let bottomBand: Double
    let showArcs: Bool
    let hasFloatingRightRail: Bool
    let holeLengthYards: Int
    let elevationDeltaFeet: Double?
    let wind: WindCondition
    let tendencies: ClubTendencies
    let driverCarryYards: Int?
    /// Where the right-rail magnifier put the target, as a fraction of the home framing. Nil keeps the planned target.
    let resetTarget: NormalizedHolePoint?
    let resetToken: Int
    /// Reports the target as a fraction of the home framing, so the Wind sheet and other planners follow it.
    let onTargetChanged: (NormalizedHolePoint?) -> Void

    @State private var position: MapCameraPosition = .automatic
    @State private var projection: PlayMapProjection?
    @State private var home: PlayMapProjection?
    @State private var labelCenter: SyncSurveyPoint?
    @State private var labelDistance: Double?
    @State private var mapSize: CGSize = .zero
    /// The target on the ground once the golfer has dragged it. Nil means the planned default on the centreline.
    @State private var targetGround: SyncSurveyPoint?
    @State private var dragStart: CGPoint?
    /// True until the camera reports its first resting position for this hole and size; that position is the home framing.
    @State private var awaitingHome = true
    private let space = "playLiveMap"

    var body: some View {
        if let built = SatelliteHoleLayer(map: map, elevation: elevation) {
            let layer = framed(built)
            GeometryReader { proxy in
                let size = proxy.size
                ZStack(alignment: .bottomLeading) {
                    mapBody(layer: layer, size: size)
                    if let projection {
                        plannerOverlay(layer: layer, projection: projection)
                    }
                    if let projection, let home, PlayMapRecenterRule.isAway(home: home, current: projection, layer: layer) {
                        recenterButton(layer: layer, size: size)
                    }
                }
                .coordinateSpace(name: space)
                .onAppear { mapSize = size }
                .onChange(of: size) { oldSize, newSize in
                    mapSize = newSize
                    // A meaningfully new size (rotation, Duo layout) gets the hole's home framing again.
                    let changed = abs(oldSize.width - newSize.width) > 1 || abs(oldSize.height - newSize.height) > 1
                    if changed, oldSize.width > 1, oldSize.height > 1 {
                        resetCamera(layer: layer, size: newSize)
                    } else {
                        home = nil
                        awaitingHome = true
                    }
                }
                .onChange(of: holeKey) { _, _ in
                    targetGround = nil
                    onTargetChanged(nil)
                    resetCamera(layer: layer, size: size)
                }
                .onChange(of: resetToken) { _, _ in
                    applyReset(layer: layer)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("survey.satellite")
        }
    }

    private func framed(_ built: SatelliteHoleLayer) -> SatelliteHoleLayer {
        var copy = built
        if floatingChrome { copy.playHUDBottomBand = bottomBand }
        if !floatingChrome { copy.teeLabelSideOffset = 14 }
        return copy
    }

    // MARK: Map

    private func mapBody(layer: SatelliteHoleLayer, size: CGSize) -> some View {
        let homeCamera = layer.camera(.wholeHole, size: size)
        let labelAt = labelCenter ?? SyncSurveyPoint(latitude: homeCamera.centerCoordinate.latitude,
                                                     longitude: homeCamera.centerCoordinate.longitude)
        let placed = layer.placements(center: labelAt, distance: labelDistance ?? homeCamera.distance, size: size,
                                      reserved: SurveySatelliteHoleView.reservedAreas(size: size, expandButton: false,
                                                                                      fullBleed: true,
                                                                                      floatingChrome: floatingChrome,
                                                                                      bottomBand: bottomBand) + obstacles(layer: layer, size: size),
                                      framing: .wholeHole)
        return MapReader { reader in
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                ForEach(layer.rings) { ring in
                    switch ring.kind {
                    case .fairway:
                        MapPolygon(coordinates: ring.points).foregroundStyle(SatelliteHoleMap.fairwayLine.opacity(0.14))
                            .stroke(SatelliteHoleMap.fairwayLine.opacity(0.85), lineWidth: 1.2)
                    case .water:
                        MapPolygon(coordinates: ring.points).foregroundStyle(SatelliteHoleMap.waterLine.opacity(0.22))
                            .stroke(SatelliteHoleMap.waterLine, lineWidth: 1.5)
                    case .bunker:
                        MapPolygon(coordinates: ring.points).foregroundStyle(Color.white.opacity(0.28))
                            .stroke(Color.white.opacity(0.95), lineWidth: 1.4)
                    case .green:
                        MapPolygon(coordinates: ring.points).foregroundStyle(SatelliteHoleMap.greenLine.opacity(0.26))
                            .stroke(SatelliteHoleMap.greenLine, lineWidth: 2)
                    }
                }
                MapPolyline(coordinates: layer.line)
                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4, 5]))
                ForEach(Array(showArcs ? layer.arcs.enumerated() : [].enumerated()), id: \.offset) { _, arc in
                    MapPolyline(coordinates: arc.points)
                        .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                // The shot line is drawn in ground coordinates, so it follows the tee, target and green exactly.
                if let target = currentTarget(layer: layer) {
                    MapPolyline(coordinates: [coordinate(layer.teePoint), coordinate(target), coordinate(layer.greenPoint)])
                        .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
                ForEach(placed, id: \.placement.id) { item in
                    if item.placement.hasLeader {
                        MapPolyline(coordinates: [
                            CLLocationCoordinate2D(latitude: item.label.anchor.latitude, longitude: item.label.anchor.longitude),
                            leaderEnd(item.placement, layer: layer, center: labelAt, distance: labelDistance ?? homeCamera.distance, size: size),
                        ])
                        .stroke(Color.white.opacity(0.9), lineWidth: 1)
                    }
                    Annotation("", coordinate: layer.coordinate(x: item.placement.rect.midX, y: item.placement.rect.midY,
                                                                center: labelAt, distance: labelDistance ?? homeCamera.distance, size: size),
                               anchor: .center) {
                        SatelliteLabelChip(label: item.label)
                    }
                }
            }
            .mapStyle(.imagery(elevation: .flat))
            .mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { context in
                updateProjection(reader: reader, camera: context.camera, size: size, layer: layer)
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                updateProjection(reader: reader, camera: context.camera, size: size, layer: layer)
                captureHomeIfNeeded()
                labelCenter = SyncSurveyPoint(latitude: context.camera.centerCoordinate.latitude,
                                              longitude: context.camera.centerCoordinate.longitude)
                labelDistance = context.camera.distance
            }
            .onAppear {
                position = .camera(homeCamera)
            }
        }
    }

    private func coordinate(_ p: SyncSurveyPoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
    }

    private func leaderEnd(_ p: SurveyLabelLayout.Placement, layer: SatelliteHoleLayer, center: SyncSurveyPoint,
                           distance: Double, size: CGSize) -> CLLocationCoordinate2D {
        let x = min(max(p.anchorX, p.rect.x), p.rect.maxX)
        let y = min(max(p.anchorY, p.rect.y), p.rect.maxY)
        return layer.coordinate(x: x, y: y, center: center, distance: distance, size: size)
    }

    /// Reads the live scale from MapKit: the screen distance between two ground points a known distance apart.
    private func updateProjection(reader: MapProxy, camera: MapCamera, size: CGSize, layer: SatelliteHoleLayer) {
        guard size.width > 1, size.height > 1 else { return }
        let proj = layer.hole.projection
        let center = SyncSurveyPoint(latitude: camera.centerCoordinate.latitude, longitude: camera.centerCoordinate.longitude)
        let c = proj.project(center)
        let a = proj.unproject(SurveyXY(x: c.x, y: c.y - 50))
        let b = proj.unproject(SurveyXY(x: c.x, y: c.y + 50))
        var pointsPerMeter: Double
        if let pa = reader.convert(coordinate(a), to: .local), let pb = reader.convert(coordinate(b), to: .local),
           abs(pb.y - pa.y) > 0.5 {
            pointsPerMeter = Double(abs(pb.y - pa.y)) / 100
        } else {
            pointsPerMeter = 1 / (camera.distance * SatelliteHoleLayer.groundPerDistance / Double(size.height))
        }
        let next = PlayMapProjection(center: center, pointsPerMeter: pointsPerMeter, size: size)
        projection = next
    }

    /// Records the resting camera as home once per hole and size, measured the same way as every later camera.
    private func captureHomeIfNeeded() {
        guard awaitingHome, let projection else { return }
        home = projection
        awaitingHome = false
    }

    private func resetCamera(layer: SatelliteHoleLayer, size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let camera = layer.camera(.wholeHole, size: size)
        withAnimation(.easeInOut(duration: 0.35)) { position = .camera(camera) }
        labelCenter = nil
        labelDistance = nil
        home = nil
        awaitingHome = true
    }

    private func recenterButton(layer: SatelliteHoleLayer, size: CGSize) -> some View {
        Button {
            resetCamera(layer: layer, size: size)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "scope").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                Text("Recenter").font(YardageBook.text(.footnote, weight: .semibold))
            }
            .foregroundStyle(YardageBook.ink)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .background(YardageBook.paper, in: Capsule())
            .overlay(Capsule().stroke(YardageBook.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        // Above the hole switcher on compact portrait; just above the bottom edge on the Duo layouts.
        .padding(.bottom, floatingChrome ? CGFloat(bottomBand) + 8 : 16)
        .accessibilityLabel("Recenter the map on the hole")
        .accessibilityIdentifier("play.hud.recenterMap")
    }

    // MARK: Shot planner

    /// Default target on the centreline at the planned tee-shot fraction.
    private func defaultTarget(layer: SatelliteHoleLayer) -> SyncSurveyPoint {
        let fraction = HoleShotPlanner.defaultTargetFraction(holeLengthYards: holeLengthYards, driverCarryYards: driverCarryYards)
        return layer.centerlinePoint(fraction: fraction) ?? layer.greenPoint
    }

    private func currentTarget(layer: SatelliteHoleLayer) -> SyncSurveyPoint? {
        targetGround ?? defaultTarget(layer: layer)
    }

    private func applyReset(layer: SatelliteHoleLayer) {
        onTargetChanged(nil)
        guard let resetTarget, let home else {
            targetGround = nil
            return
        }
        let screen = CGPoint(x: CGFloat(resetTarget.x) * home.size.width, y: CGFloat(resetTarget.y) * home.size.height)
        targetGround = home.groundPoint(at: screen, layer: layer)
    }

    private func plan(layer: SatelliteHoleLayer, projection: PlayMapProjection) -> (plan: HoleShotPlan, tee: CGPoint, target: CGPoint, green: CGPoint)? {
        guard let target = currentTarget(layer: layer) else { return nil }
        let teePt = projection.screenPoint(of: layer.teePoint, layer: layer)
        let targetPt = projection.screenPoint(of: target, layer: layer)
        let greenPt = projection.screenPoint(of: layer.greenPoint, layer: layer)
        let size = projection.size
        let plan = HoleShotPlanner.plan(
            holeLengthYards: holeLengthYards,
            elevationDeltaFeet: elevationDeltaFeet,
            wind: wind,
            target: projection.normalized(targetPt),
            tee: projection.normalized(teePt),
            green: projection.normalized(greenPt),
            competitionMode: false,
            tendencies: tendencies,
            horizontalScale: Double(size.width / max(size.height, 1)),
            clampTarget: false
        )
        return (plan, teePt, targetPt, greenPt)
    }

    private func obstacles(layer: SatelliteHoleLayer, size: CGSize) -> [SurveyLabelLayout.Rect] {
        guard let projection, let built = plan(layer: layer, projection: projection) else { return [] }
        return PlayHUDCalloutLayout.obstacles(plan: built.plan, size: size, hasFloatingRightRail: hasFloatingRightRail)
    }

    @ViewBuilder
    private func plannerOverlay(layer: SatelliteHoleLayer, projection: PlayMapProjection) -> some View {
        if let built = plan(layer: layer, projection: projection) {
            ZStack {
                PlayShotMarks(tee: built.tee, target: built.target, green: built.green)
                    .allowsHitTesting(false)

                // Generous 64 pt handle centred on the reticle: dragging it moves the target to the ground under the finger.
                Color.clear
                    .frame(width: 64, height: 64)
                    .contentShape(Circle())
                    .position(built.target)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                            .onChanged { value in
                                if dragStart == nil { dragStart = built.target }
                                guard let start = dragStart else { return }
                                let moved = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
                                let ground = projection.groundPoint(at: moved, layer: layer)
                                targetGround = ground
                                if let home { onTargetChanged(home.normalized(home.screenPoint(of: ground, layer: layer))) }
                            }
                            .onEnded { _ in dragStart = nil }
                    )
                    .accessibilityLabel("Target crosshair, drag to move")
                    .accessibilityIdentifier("play.hud.targetDragLayer")

                PlayApproachCallout(plan: built.plan)
                    .position(PlayHUDCalloutLayout.approachCenter(plan: built.plan, size: projection.size))
                    .allowsHitTesting(false)
                PlayTeeShotCallout(plan: built.plan)
                    .position(PlayHUDCalloutLayout.teeShotCenter(plan: built.plan, size: projection.size,
                                                                 hasFloatingRightRail: hasFloatingRightRail))
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Tee dot, green pin dot and the target reticle, drawn at screen points projected from ground coordinates.
struct PlayShotMarks: View {
    let tee: CGPoint
    let target: CGPoint
    let green: CGPoint

    var body: some View {
        Canvas { ctx, _ in
            let teeDot = CGRect(x: tee.x - 5, y: tee.y - 5, width: 10, height: 10)
            ctx.fill(Path(ellipseIn: teeDot), with: .color(.white))
            ctx.stroke(Path(ellipseIn: teeDot), with: .color(PlayHUDPalette.carbon), lineWidth: 1.5)

            let pinDot = CGRect(x: green.x - 4.5, y: green.y - 4.5, width: 9, height: 9)
            ctx.fill(Path(ellipseIn: pinDot), with: .color(.white))
            ctx.stroke(Path(ellipseIn: pinDot), with: .color(PlayHUDPalette.carbon), lineWidth: 1.5)

            let r: CGFloat = 24
            let reticleRect = CGRect(x: target.x - r, y: target.y - r, width: r * 2, height: r * 2)
            ctx.stroke(Path(ellipseIn: reticleRect), with: .color(.white), lineWidth: 1.8)

            var ticks = Path()
            let tickLen: CGFloat = 7
            ticks.move(to: CGPoint(x: target.x, y: target.y - r))
            ticks.addLine(to: CGPoint(x: target.x, y: target.y - r + tickLen))
            ticks.move(to: CGPoint(x: target.x, y: target.y + r))
            ticks.addLine(to: CGPoint(x: target.x, y: target.y + r - tickLen))
            ticks.move(to: CGPoint(x: target.x - r, y: target.y))
            ticks.addLine(to: CGPoint(x: target.x - r + tickLen, y: target.y))
            ticks.move(to: CGPoint(x: target.x + r, y: target.y))
            ticks.addLine(to: CGPoint(x: target.x + r - tickLen, y: target.y))
            ctx.stroke(ticks, with: .color(.white), lineWidth: 1.6)

            let centerDot = CGRect(x: target.x - 3.5, y: target.y - 3.5, width: 7, height: 7)
            ctx.fill(Path(ellipseIn: centerDot), with: .color(.white))
        }
    }
}

/// Target → Green callout, the same look as the sketch overlay's.
struct PlayApproachCallout: View {
    let plan: HoleShotPlan

    var body: some View {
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
}

/// Tee → Target callout, the same look as the sketch overlay's.
struct PlayTeeShotCallout: View {
    let plan: HoleShotPlan

    var body: some View {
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
