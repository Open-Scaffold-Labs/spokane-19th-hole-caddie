import Foundation

// Map math for course surveys: a local equirectangular projection (good for a few hundred yards) rotated so the
// tee-to-green line points straight "up" (+y), plus slope and contour extraction from the green elevation grid.
// Pure value types with no I/O, so the renderers stay thin and everything here is unit-testable.

/// A point in the projected plane, metres from the reference point. +x is rotated "east", +y is "up the hole".
public struct SurveyXY: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: SurveyXY) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// Equirectangular projection about a reference point, then a rotation about that same point. With
/// `teeToGreen(tee:green:)` the green lands due "north" of the tee (+y), matching the yardage-book convention.
public struct SurveyProjection: Equatable, Sendable {
    public static let earthRadiusMeters = 6_371_000.0
    public static let metersPerYard = 0.9144

    public let reference: SyncSurveyPoint
    public let rotationRadians: Double

    public init(reference: SyncSurveyPoint, rotationRadians: Double) {
        self.reference = reference
        self.rotationRadians = rotationRadians
    }

    /// Rotation that puts the green straight ahead of the tee: `f(v) = [x·c − y·s, x·s + y·c]` with
    /// θ = π/2 − atan2(dy, dx) maps the tee→green vector to (0, +length).
    public static func teeToGreen(tee: SyncSurveyPoint, green: SyncSurveyPoint) -> SurveyProjection {
        let unrotated = SurveyProjection(reference: tee, rotationRadians: 0)
        let delta = unrotated.project(green)
        let rotation = Double.pi / 2 - atan2(delta.y, delta.x)
        return SurveyProjection(reference: tee, rotationRadians: rotation)
    }

    public func project(_ point: SyncSurveyPoint) -> SurveyXY {
        let latitudeScale = cos(reference.latitude * .pi / 180)
        let rawX = (point.longitude - reference.longitude) * .pi / 180 * SurveyProjection.earthRadiusMeters * latitudeScale
        let rawY = (point.latitude - reference.latitude) * .pi / 180 * SurveyProjection.earthRadiusMeters
        let cosine = cos(rotationRadians)
        let sine = sin(rotationRadians)
        return SurveyXY(x: rawX * cosine - rawY * sine, y: rawX * sine + rawY * cosine)
    }
}

/// Slopes and contour lines read from a green elevation grid.
public enum SurveyGreenAnalytics {
    /// Per-cell gradient: magnitude as a percent rise, and the unit direction water runs (in grid axes).
    public struct CellSlope: Equatable, Sendable {
        public let magnitudePercent: Double
        public let downEast: Double
        public let downNorth: Double

        public init(magnitudePercent: Double, downEast: Double, downNorth: Double) {
            self.magnitudePercent = magnitudePercent
            self.downEast = downEast
            self.downNorth = downNorth
        }
    }

    /// A straight contour segment between two points in grid coordinates (column, row as doubles).
    public struct ContourSegment: Equatable, Sendable {
        public let fromColumn: Double
        public let fromRow: Double
        public let toColumn: Double
        public let toRow: Double
    }

    /// Central-difference gradient for every on-green cell; off-green and edge cells come back nil.
    /// Magnitude is rise-over-run as a percent: centimetres of height over centimetres of run.
    public static func slopes(grid: SyncSurveyGreenGrid) -> [[CellSlope?]] {
        (0..<grid.rows).map { row in
            (0..<grid.columns).map { column -> CellSlope? in
                guard grid.isGreen(row: row, column: column),
                      let west = grid.height(row: row, column: column - 1),
                      let east = grid.height(row: row, column: column + 1),
                      let north = grid.height(row: row - 1, column: column),
                      let south = grid.height(row: row + 1, column: column)
                else { return nil }
                // Grid rows run north→south, so "north" is the row above.
                let dzEastCm = Double(east - west) / 2
                let dzNorthCm = Double(north - south) / 2
                let runEastCm = grid.cellSizeM.east * 100
                let runNorthCm = grid.cellSizeM.north * 100
                let slopeEast = dzEastCm / runEastCm
                let slopeNorth = dzNorthCm / runNorthCm
                let magnitude = (slopeEast * slopeEast + slopeNorth * slopeNorth).squareRoot() * 100
                guard magnitude > 0.0001 else {
                    return CellSlope(magnitudePercent: 0, downEast: 0, downNorth: 0)
                }
                // Water runs opposite the gradient.
                return CellSlope(magnitudePercent: magnitude,
                                 downEast: -slopeEast / (magnitude / 100),
                                 downNorth: -slopeNorth / (magnitude / 100))
            }
        }
    }

    /// Severity ramp shared by the renderer: 0…1 with a soft knee, so everyday 1–2% slopes stay quiet and the rare
    /// 4%+ slope stands out. Same curve the web yardage book uses.
    public static func severity(magnitudePercent: Double) -> Double {
        min(pow(magnitudePercent / 4.0, 1.3), 1)
    }

    /// Contour levels: every 5 cm, with every second one (10 cm) flagged major.
    public static func contourLevelsCm(grid: SyncSurveyGreenGrid) -> [(level: Int, major: Bool)] {
        var low = Int.max
        var high = Int.min
        for row in 0..<grid.rows {
            for column in 0..<grid.columns where grid.isGreen(row: row, column: column) {
                if let height = grid.height(row: row, column: column) {
                    low = min(low, height)
                    high = max(high, height)
                }
            }
        }
        guard low <= high else { return [] }
        // Skip the level equal to the grid minimum: the grid floor is off-green rough, and a contour exactly on it
        // would ring every zero cell without saying anything about the green itself.
        let first = (low / 5 + 1) * 5
        guard first <= high else { return [] }
        return stride(from: first, through: high, by: 5).map { (level: $0, major: $0 % 10 == 0) }
    }

    /// Marching squares over the grid nodes for one level. Heights live on nodes (rows × columns); segments come
    /// back in grid coordinates so the renderer can scale them straight into its canvas.
    public static func contourSegments(grid: SyncSurveyGreenGrid, levelCm: Int) -> [ContourSegment] {
        let level = Double(levelCm)
        var segments: [ContourSegment] = []
        guard grid.rows > 1, grid.columns > 1 else { return segments }

        func height(_ row: Int, _ column: Int) -> Double? {
            grid.height(row: row, column: column).map(Double.init)
        }
        // Interpolated crossing on an edge between two nodes.
        func cross(_ a: Double, _ b: Double, _ fa: Double, _ fb: Double) -> Double {
            a + (b - a) * ((level - fa) / (fb - fa))
        }

        for row in 0..<(grid.rows - 1) {
            for column in 0..<(grid.columns - 1) {
                guard let nw = height(row, column), let ne = height(row, column + 1),
                      let sw = height(row + 1, column), let se = height(row + 1, column + 1)
                else { continue }
                var index = 0
                if nw >= level { index |= 8 }
                if ne >= level { index |= 4 }
                if se >= level { index |= 2 }
                if sw >= level { index |= 1 }
                guard index != 0, index != 15 else { continue }

                let top = (column: cross(Double(column), Double(column + 1), nw, ne), row: Double(row))
                let bottom = (column: cross(Double(column), Double(column + 1), sw, se), row: Double(row + 1))
                let left = (column: Double(column), row: cross(Double(row), Double(row + 1), nw, sw))
                let right = (column: Double(column + 1), row: cross(Double(row), Double(row + 1), ne, se))

                func emit(_ p: (column: Double, row: Double), _ q: (column: Double, row: Double)) {
                    segments.append(ContourSegment(fromColumn: p.column, fromRow: p.row,
                                                   toColumn: q.column, toRow: q.row))
                }
                switch index {
                case 1, 14: emit(left, bottom)
                case 2, 13: emit(bottom, right)
                case 3, 12: emit(left, right)
                case 4, 11: emit(top, right)
                case 5: emit(top, left); emit(bottom, right)
                case 6, 9: emit(top, bottom)
                case 7, 8: emit(left, top)
                case 10: emit(top, right); emit(left, bottom)
                default: break
                }
            }
        }
        return segments
    }
}
