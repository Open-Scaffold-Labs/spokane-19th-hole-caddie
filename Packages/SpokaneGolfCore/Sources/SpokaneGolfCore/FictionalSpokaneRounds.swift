import Foundation

/// Three invented rounds with fictional players. Some holes are left unscored so the live screens have state to show.
public enum FictionalSpokaneRounds {
    public static let all: [Round] = [downriverFourball, indianCanyonSkins, qualchanNassau]

    public static func rounds(for course: SpokaneCourse) -> [Round] {
        all.filter { $0.course == course }
    }

    public static func round(id: String) -> Round? {
        all.first { $0.id == id }
    }

    public static let downriverFourball = Round(
        id: "sample-downriver-fourball",
        title: "Downriver Morning Fourball",
        course: .downriver,
        date: Date(timeIntervalSince1970: 1_791_000_000),
        players: [
            Player(id: "dr-avery", name: "Avery", handicap: 10),
            Player(id: "dr-blake", name: "Blake", handicap: 6),
            Player(id: "dr-casey", name: "Casey", handicap: 16),
            Player(id: "dr-drew", name: "Drew", handicap: 4),
        ],
        scores: [
            "dr-avery": card([4, 5, 3, 5, 4, 4, 4, 5, 5, 4, 6, 3, 4]),
            "dr-blake": card([4, 4, 3, 6, 4, 5, 3, 5, 4, 5, 5, 3, 4]),
            "dr-casey": card([5, 5, 4, 5, 5, 5, 3, 6, 5, 4, 6, 4, 5]),
            "dr-drew": card([4, 4, 3, 5, 4, 4, 3, 5, 4, 4, 5, 4]),
        ],
        isSampleData: true
    )

    public static let indianCanyonSkins = Round(
        id: "sample-indian-canyon-skins",
        title: "Indian Canyon Skins Match",
        course: .indianCanyon,
        date: Date(timeIntervalSince1970: 1_791_100_000),
        players: [
            Player(id: "ic-elliot", name: "Elliot", handicap: 9),
            Player(id: "ic-frankie", name: "Frankie", handicap: 14),
            Player(id: "ic-gray", name: "Gray", handicap: 2),
            Player(id: "ic-harper", name: "Harper", handicap: 20),
        ],
        scores: [
            "ic-elliot": card([4, 5, 5, 3, 4, 5, 3, 5, 4]),
            "ic-frankie": card([5, 4, 6, 3, 4, 4, 4, 5, 5]),
            "ic-gray": card([4, 4, 5, 4, 4, 4, 3, 5, 4]),
            "ic-harper": card([5, 5, 5, 3, 5, 4, 3, 6, 4]),
        ],
        isSampleData: true
    )

    public static let qualchanNassau = Round(
        id: "sample-qualchan-nassau",
        title: "Qualchan Sunset Nassau",
        course: .creekAtQualchan,
        date: Date(timeIntervalSince1970: 1_791_200_000),
        players: [
            Player(id: "qc-juno", name: "Juno", handicap: 8),
            Player(id: "qc-kai", name: "Kai", handicap: 12),
            Player(id: "qc-laurel", name: "Laurel", handicap: 15),
            Player(id: "qc-marlow", name: "Marlow", handicap: 3),
        ],
        scores: [
            "qc-juno": card([4, 6, 3, 4, 5, 3, 5, 4, 4, 5, 3]),
            "qc-kai": card([5, 5, 4, 5, 4, 4, 6, 4, 5, 4, 3]),
            "qc-laurel": card([5, 6, 3, 5, 5, 4, 5, 5, 4, 4, 4]),
            "qc-marlow": card([4, 5, 3, 4, 4, 3, 5, 4, 4, 4]),
        ],
        isSampleData: true
    )

    /// Strokes for holes 1, 2, 3, ... in order.
    private static func card(_ strokes: [Int]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (index, value) in strokes.enumerated() { result[index + 1] = value }
        return result
    }
}
