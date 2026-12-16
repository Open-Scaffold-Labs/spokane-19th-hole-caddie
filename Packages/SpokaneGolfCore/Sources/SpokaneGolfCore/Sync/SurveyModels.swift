import Foundation

// Wire models for the course-survey endpoints on the shared API (server/, phase 8). Pure Foundation: no networking
// here — the network client lives in App/Spokane19thHoleCaddie/Sync. Field names match the JSON the server proxies
// (snake_case section keys, camelCase inside), and every field the renderer does not need is optional or ignored, so
// a provider payload with extra keys still decodes.
//
// License posture (TEAM.md, phase 8): survey data is display-only for the signed-in golfer, held in memory for the
// session at most — these models are never persisted on device.

/// A WGS84 coordinate, the shape the provider emits for tees, greens and centerlines.
public struct SyncSurveyPoint: Codable, Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// GeoJSON geometry, decoded only as far as the renderers need: polygon rings as survey points. Polygon and
/// MultiPolygon are normalised to the same list-of-polygons; anything else decodes to an empty polygon list with the
/// original type string kept for debugging.
public struct SyncSurveyGeometry: Codable, Equatable, Sendable {
    public let type: String
    public let polygons: [[[SyncSurveyPoint]]]

    public init(type: String, polygons: [[[SyncSurveyPoint]]]) {
        self.type = type
        self.polygons = polygons
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        switch type {
        case "Polygon":
            let rings = try container.decode([[[Double]]].self, forKey: .coordinates)
            polygons = [rings.map(Self.ring)]
        case "MultiPolygon":
            let all = try container.decode([[[[Double]]]].self, forKey: .coordinates)
            polygons = all.map { $0.map(Self.ring) }
        default:
            polygons = []
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        switch type {
        case "Polygon":
            try container.encode(polygons.first?.map(Self.coords) ?? [], forKey: .coordinates)
        case "MultiPolygon":
            try container.encode(polygons.map { $0.map(Self.coords) }, forKey: .coordinates)
        default:
            try container.encode([[[Double]]](), forKey: .coordinates)
        }
    }

    private enum CodingKeys: String, CodingKey { case type, coordinates }

    /// GeoJSON positions are [longitude, latitude].
    private static func ring(_ positions: [[Double]]) -> [SyncSurveyPoint] {
        positions.compactMap { position in
            guard position.count >= 2 else { return nil }
            return SyncSurveyPoint(latitude: position[1], longitude: position[0])
        }
    }

    private static func coords(_ ring: [SyncSurveyPoint]) -> [[Double]] {
        ring.map { [$0.longitude, $0.latitude] }
    }
}

public struct SyncSurveyFeature: Codable, Equatable, Sendable {
    public let geometry: SyncSurveyGeometry?

    public init(geometry: SyncSurveyGeometry?) {
        self.geometry = geometry
    }
}

public struct SyncSurveyFeatureCollection: Codable, Equatable, Sendable {
    public let features: [SyncSurveyFeature]

    public init(features: [SyncSurveyFeature]) {
        self.features = features
    }
}

/// The `get_hole` section of a hole map: facts plus the points the map renderer draws.
public struct SyncSurveyHoleData: Codable, Equatable, Sendable {
    public struct Green: Codable, Equatable, Sendable {
        public let front: SyncSurveyPoint?
        public let center: SyncSurveyPoint?
        public let back: SyncSurveyPoint?
        public let depthYards: Int?

        public init(front: SyncSurveyPoint?, center: SyncSurveyPoint?, back: SyncSurveyPoint?, depthYards: Int?) {
            self.front = front
            self.center = center
            self.back = back
            self.depthYards = depthYards
        }
    }

    public let par: Int?
    public let yards: Int?
    public let tee: SyncSurveyPoint?
    public let green: Green?
    public let centerline: [SyncSurveyPoint]?

    public init(par: Int?, yards: Int?, tee: SyncSurveyPoint?, green: Green?, centerline: [SyncSurveyPoint]?) {
        self.par = par
        self.yards = yards
        self.tee = tee
        self.green = green
        self.centerline = centerline
    }
}

/// `GET /api/v1/courses/:course/surveys/holes/:hole/map`: every section the proxy could fetch, `null` when the
/// provider has none (a hole without bunkers or water is normal), plus attribution and cache metadata the proxy adds.
public struct SyncSurveyHoleMap: Codable, Equatable, Sendable {
    public let hole: SyncSurveyHoleData?
    public let greenShape: SyncSurveyFeatureCollection?
    public let fairway: SyncSurveyFeatureCollection?
    public let bunkers: SyncSurveyFeatureCollection?
    public let water: SyncSurveyFeatureCollection?
    public let attribution: [String]
    public let fetchedAt: Date
    public let cached: Bool

    public init(hole: SyncSurveyHoleData?, greenShape: SyncSurveyFeatureCollection?,
                fairway: SyncSurveyFeatureCollection?, bunkers: SyncSurveyFeatureCollection?,
                water: SyncSurveyFeatureCollection?, attribution: [String], fetchedAt: Date, cached: Bool) {
        self.hole = hole
        self.greenShape = greenShape
        self.fairway = fairway
        self.bunkers = bunkers
        self.water = water
        self.attribution = attribution
        self.fetchedAt = fetchedAt
        self.cached = cached
    }

    private enum CodingKeys: String, CodingKey {
        case hole = "get_hole"
        case greenShape = "get_green_shape"
        case fairway = "get_fairway"
        case bunkers = "get_bunkers"
        case water = "get_water"
        case attribution, fetchedAt, cached
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hole = try container.decodeIfPresent(SyncSurveyHoleData.self, forKey: .hole)
        greenShape = try Self.collection(from: container, key: .greenShape)
        fairway = try Self.collection(from: container, key: .fairway)
        bunkers = try Self.collection(from: container, key: .bunkers)
        water = try Self.collection(from: container, key: .water)
        attribution = try container.decodeIfPresent([String].self, forKey: .attribution) ?? []
        fetchedAt = try container.surveyDate(forKey: .fetchedAt)
        cached = try container.decodeIfPresent(Bool.self, forKey: .cached) ?? false
    }

    /// The shape sections arrive as the provider's FeatureCollection envelope (`{ "features": { ... } }`), not the
    /// bare collection — decode through one more level.
    private static func collection(from container: KeyedDecodingContainer<CodingKeys>,
                                   key: CodingKeys) throws -> SyncSurveyFeatureCollection? {
        struct Envelope: Decodable { let features: SyncSurveyFeatureCollection? }
        guard let envelope = try container.decodeIfPresent(Envelope.self, forKey: key) else { return nil }
        return envelope.features
    }
}

/// Shared tolerant `fetchedAt` decoding for every survey response type.
extension KeyedDecodingContainer {
    fileprivate func surveyDate(forKey key: Key) throws -> Date {
        let raw = try decode(String.self, forKey: key)
        guard let date = SyncSurveyISO8601.parse(raw) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self,
                                                   debugDescription: "fetchedAt is not an ISO-8601 date")
        }
        return date
    }
}

/// The elevation grid section of `GET .../green`: rows × columns of heights in centimetres above the grid's lowest
/// point, a "0"/"1" mask marking green cells, and the grid's corner coordinates.
public struct SyncSurveyGreenGrid: Codable, Equatable, Sendable {
    public struct CellSize: Codable, Equatable, Sendable {
        public let east: Double
        public let north: Double

        public init(east: Double, north: Double) {
            self.east = east
            self.north = north
        }
    }

    public struct Corners: Codable, Equatable, Sendable {
        /// Each corner is [longitude, latitude].
        public let nw: [Double]
        public let ne: [Double]
        public let se: [Double]
        public let sw: [Double]

        public init(nw: [Double], ne: [Double], se: [Double], sw: [Double]) {
            self.nw = nw
            self.ne = ne
            self.se = se
            self.sw = sw
        }
    }

    public let rows: Int
    public let columns: Int
    public let cellSizeM: CellSize
    public let cornersLngLat: Corners
    public let heightsCm: [[Int]]
    public let greenMask: [String]
    public let downsampleFactor: Int?

    public init(rows: Int, columns: Int, cellSizeM: CellSize, cornersLngLat: Corners,
                heightsCm: [[Int]], greenMask: [String], downsampleFactor: Int?) {
        self.rows = rows
        self.columns = columns
        self.cellSizeM = cellSizeM
        self.cornersLngLat = cornersLngLat
        self.heightsCm = heightsCm
        self.greenMask = greenMask
        self.downsampleFactor = downsampleFactor
    }

    /// True when (row, column) is on the green according to the mask. Out-of-range cells are off the green.
    public func isGreen(row: Int, column: Int) -> Bool {
        guard row >= 0, row < greenMask.count, column >= 0 else { return false }
        let line = greenMask[row]
        guard column < line.count else { return false }
        return line[line.index(line.startIndex, offsetBy: column)] == "1"
    }

    /// Height in centimetres, or nil outside the grid.
    public func height(row: Int, column: Int) -> Int? {
        guard row >= 0, row < heightsCm.count, column >= 0, column < heightsCm[row].count else { return nil }
        return heightsCm[row][column]
    }
}

/// `GET /api/v1/courses/:course/surveys/holes/:hole/green`: the grid, the green outline, and cache metadata.
public struct SyncSurveyGreen: Codable, Equatable, Sendable {
    public let grid: SyncSurveyGreenGrid
    public let outline: SyncSurveyGeometry?
    public let reliefOnGreenFt: Double?
    public let attribution: [String]
    public let fetchedAt: Date
    public let cached: Bool

    public init(grid: SyncSurveyGreenGrid, outline: SyncSurveyGeometry?, reliefOnGreenFt: Double?,
                attribution: [String], fetchedAt: Date, cached: Bool) {
        self.grid = grid
        self.outline = outline
        self.reliefOnGreenFt = reliefOnGreenFt
        self.attribution = attribution
        self.fetchedAt = fetchedAt
        self.cached = cached
    }

    private enum CodingKeys: String, CodingKey { case grid, outline, reliefOnGreenFt, attribution, fetchedAt, cached }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        grid = try container.decode(SyncSurveyGreenGrid.self, forKey: .grid)
        outline = try container.decodeIfPresent(SyncSurveyGeometry.self, forKey: .outline)
        reliefOnGreenFt = try container.decodeIfPresent(Double.self, forKey: .reliefOnGreenFt)
        attribution = try container.decodeIfPresent([String].self, forKey: .attribution) ?? []
        fetchedAt = try container.surveyDate(forKey: .fetchedAt)
        cached = try container.decodeIfPresent(Bool.self, forKey: .cached) ?? false
    }
}

/// `POST/GET .../surveys/prefetch`: the server-side walk that warms every hole of a course into its cache.
public struct SyncSurveyPrefetchStatus: Codable, Equatable, Sendable {
    public let state: String
    public let done: Int
    public let total: Int
    public let failed: Int

    public init(state: String, done: Int, total: Int, failed: Int) {
        self.state = state
        self.done = done
        self.total = total
        self.failed = failed
    }
}

/// ISO-8601 parsing that accepts both `…Z` and `…ss.SSSZ`, independent of the shared decoder's strategy.
/// Formatters are built per call: they are not Sendable, and survey responses are rare enough that two short-lived
/// formatters cost nothing next to the network round trip.
enum SyncSurveyISO8601 {
    static func parse(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}
