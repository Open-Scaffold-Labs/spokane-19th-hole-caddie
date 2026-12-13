import Foundation

/// Plain-language sentences for anything a game setup can throw, so no enum case name ever reaches the screen.
public enum GameErrorMessages {
    public static let fallback = "This game could not start. Check the players and the stake, then try again."

    public static func message(for error: Error) -> String {
        if let error = error as? GameConfigError { return message(for: error) }
        if let error = error as? WolfError { return message(for: error) }
        if let error = error as? NassauPressError { return message(for: error) }
        if let error = error as? RoundError { return message(for: error) }
        return fallback
    }

    static func message(for error: GameConfigError) -> String {
        switch error {
        case .emptySide, .notEnoughPlayers: return "This game needs more players. Add another player and try again."
        case .unevenSides: return "Teams need the same number of players on each side."
        case .tooManyPlayersPerSide, .tooManyPlayers: return "There are too many players for this game."
        case .playerOnBothSides, .duplicatePlayer: return "Each player can only be in a game once."
        case .negativeStake: return "A stake cannot be below zero."
        case .stakeTooLarge: return "That stake is above the friendly limit for this app. Lower it and try again."
        case .tooManyPresses: return "That is more presses than a Nassau allows."
        case .invalidPressStart: return "A press has to start on a hole that has not been played."
        }
    }

    static func message(for error: WolfError) -> String {
        switch error {
        case .holeOutOfRange: return "Pick a hole from 1 to 18."
        case .unknownPartner: return "That partner is not in this round."
        case .wolfCannotPartnerSelf: return "The wolf cannot partner with themselves."
        }
    }

    static func message(for error: NassauPressError) -> String {
        switch error {
        case .invalidDownBy: return "Auto press needs a lead of at least one hole."
        }
    }

    static func message(for error: RoundError) -> String {
        switch error {
        case .invalidHole: return "Pick a hole from 1 to 18."
        case .invalidStrokes: return "Enter strokes from 1 to 15."
        case .unknownPlayer: return "That player is not in this round."
        default: return fallback
        }
    }
}
