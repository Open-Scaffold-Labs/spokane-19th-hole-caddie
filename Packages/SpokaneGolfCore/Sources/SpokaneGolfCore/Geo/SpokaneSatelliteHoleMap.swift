import Foundation

/// A satellite hole map built on this iPhone from the mapped tee and green points (SpokaneGreenPoints), for when no
/// surveyed hole map is loaded: the release build ships with no survey server configured, and the survey is also
/// unavailable offline or signed out. It carries only the real tee and green coordinates and the straight tee-to-green
/// centreline, with no fairway, green, bunker or water outlines and no elevation, so the satellite view draws Apple
/// Maps imagery turned so the hole plays up the screen, with the TEE, GREEN and yardage-arc overlays on the real hole.
public enum SpokaneSatelliteHoleMap {
    /// Shown with the map: the tee and green points come from the OpenStreetMap hole lines.
    public static let attribution = "Tee and green: © OpenStreetMap contributors (ODbL)"

    /// True when this hole has mapped tee and green points, so a coordinate-backed satellite map can be drawn.
    public static func isAvailable(course: SpokaneCourse, hole: Int) -> Bool {
        SpokaneGreenPoints.table[course]?[hole] != nil
    }

    /// The coordinate-backed hole map, or nil when this hole has no mapped tee and green (15 Esmeralda holes that
    /// OpenStreetMap does not map). Never used in place of a loaded survey: callers prefer the surveyed map.
    public static func map(course: SpokaneCourse, hole number: Int) -> SyncSurveyHoleMap? {
        guard let points = SpokaneGreenPoints.table[course]?[number] else { return nil }
        let tee = SyncSurveyPoint(latitude: points.teeLat, longitude: points.teeLon)
        let green = SyncSurveyPoint(latitude: points.greenLat, longitude: points.greenLon)
        let info = course.hole(number)
        let data = SyncSurveyHoleData(
            par: info?.par,
            yards: info?.osmLineYards,
            tee: tee,
            green: SyncSurveyHoleData.Green(front: nil, center: green, back: nil, depthYards: nil),
            centerline: [tee, green]
        )
        return SyncSurveyHoleMap(hole: data, greenShape: nil, fairway: nil, bunkers: nil, water: nil,
                                 attribution: [attribution], fetchedAt: Date(timeIntervalSince1970: 0), cached: false)
    }
}
