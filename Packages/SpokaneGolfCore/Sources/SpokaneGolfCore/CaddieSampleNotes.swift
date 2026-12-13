import Foundation

/// Sample caddie notes shown on the hole card. Invented for v1; not surveyed, not a GPS position.
public enum CaddieSampleNotes {
    public static let sampleLabel = "Sample"

    private static let pinSpots = ["front-left", "front-right", "middle", "back-left", "back-right"]
    private static let clubNotes = [
        "Tends to miss right. Aim a touch left of center.",
        "Tends to leave approach shots short. Take one more club.",
        "Tends to pull tee shots. Favor the right half of the fairway.",
        "Tends to be long with wedges. Trust the number and swing smooth.",
        "Tends to hit it thin from the rough. Pick the safer layup.",
    ]

    public static func pin(for hole: HoleInfo) -> String {
        let spot = pinSpots[(hole.number * 3 + (hole.strokeIndex ?? hole.number)) % pinSpots.count]
        let paces = 6 + (hole.number * 5) % 19
        return "Pin: \(spot), \(paces) paces on"
    }

    public static func clubTendency(for hole: HoleInfo) -> String {
        clubNotes[(hole.number + (hole.par ?? 0)) % clubNotes.count]
    }
}
