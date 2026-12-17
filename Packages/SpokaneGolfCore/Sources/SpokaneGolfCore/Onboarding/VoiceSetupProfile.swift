import Foundation

extension VoiceSetupField {
    /// The manual onboarding step that edits this field.
    public var manualStep: OnboardingStep {
        switch self {
        case .name, .passID: return .nameAndPass
        case .handicap: return .handicap
        case .homeCourse: return .homeCourse
        case .driver, .miss: return .bagAndMiss
        case .games: return .favoriteGames
        }
    }
}

extension VoiceSetupValues {
    /// Saves what voice setup captured into the same profile the manual form fills. Only answered fields change. The bag is
    /// rebuilt the way the manual flow rebuilds it: from the handicap range and the driver carry.
    public func apply(to profile: inout GolferProfile) {
        if let name { profile.name = String(name.prefix(GolferProfile.nameLimit)) }
        if skipped.contains(.passID) { profile.coursePassID = nil }
        if let pass = coursePassID { profile.coursePassID = String(pass.prefix(GolferProfile.passIDLimit)) }
        if let handicap { profile.handicapRange = handicap.range }
        if let homeCourse { profile.homeCourse = homeCourse }
        if let typicalMiss { profile.typicalMiss = typicalMiss }
        if let favoriteGames {
            let existing = profile.favoriteGames
            profile.favoriteGames = favoriteGames.map { kind in
                existing.first { $0.kind == kind } ?? GamePreference(kind: kind)
            }
        }
        if let driverYards {
            profile.rebuildBag(driverYards: driverYards)
        } else if handicap != nil {
            // No driver number from the golfer: keep their own if they entered one earlier, otherwise estimate from the new range.
            let entered = profile.driverCarryIsEntered
            let yards = entered ? (profile.driverYards ?? profile.handicapRange.typicalDriverYards) : profile.handicapRange.typicalDriverYards
            profile.rebuildBag(driverYards: yards, driverEntered: entered)
        }
    }
}
