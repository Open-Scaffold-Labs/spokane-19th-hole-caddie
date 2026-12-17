import Foundation

/// Every sentence voice setup speaks. The Android app carries the same text, so both phones sound alike.
public enum VoiceSetupPrompts {
    public static let greeting = "Let's get you set up. You can say skip, repeat, or go back any time."

    public static func question(_ field: VoiceSetupField) -> String {
        switch field {
        case .name: return "What should I call you?"
        case .passID: return "Do you have a Spokane Course Pass ID? Read it out, or say skip."
        case .handicap: return "What's your handicap index? Say a number, scratch, or just getting started. Or say skip."
        case .homeCourse: return "Which Spokane course do you play most? Downriver, Esmeralda, Indian Canyon, or the Creek at Qualchan."
        case .driver: return "About how far do you carry your driver, in yards? Or say skip."
        case .miss: return "What's your typical miss? Left, right, short, long, or pretty straight."
        case .games: return "Which games do you like to play? Nassau, skins, match play, stableford, best ball, or wolf. Or say none."
        }
    }

    /// A short, rephrased nudge after something was not understood.
    public static func hint(_ field: VoiceSetupField) -> String {
        switch field {
        case .name: return "Sorry, I didn't catch a name. Just say your first name, like Dale."
        case .passID: return "I didn't get a pass ID. Read the letters and numbers one at a time, or say skip."
        case .handicap: return "I didn't catch a handicap. Try a number like twelve point four, or say scratch, just getting started, or skip."
        case .homeCourse: return "I only know the four City courses. Say Downriver, Esmeralda, Indian Canyon, or Creek at Qualchan, or say skip."
        case .driver: return "Try a distance like two fifty, or say skip."
        case .miss: return "Try left, right, short, long, or straight."
        case .games: return "Name any of Nassau, skins, match play, stableford, best ball, or wolf. Or say none."
        }
    }

    public static let nameNeeded = "I do need something to call you on the scorecard. A first name is fine."
    public static let offerTyping = "Still not getting it. Say it once more, or say switch to typing."
    public static let firstQuestion = "That's the first question."
    public static let changePrompt = "Okay. Say change and a field name, like change handicap, or say save."
    public static let reviewHint = "Say save to finish, or change and the field you want to fix."

    /// What was heard, said back before the next question.
    public static func acknowledgement(_ field: VoiceSetupField, _ values: VoiceSetupValues) -> String {
        switch field {
        case .name:
            return "Got it, \(firstName(values.name ?? ""))."
        case .passID:
            if let pass = values.coursePassID { return "Pass ID \(spelledOut(pass))." }
            return "No pass ID, that's fine."
        case .handicap:
            guard let handicap = values.handicap else { return "No problem, I'll use a typical handicap." }
            if handicap.range == .justGettingStarted { return "Just getting started. Welcome." }
            if handicap.tenths == 0 { return "Scratch. Nice." }
            return "Handicap \(handicap.spoken)."
        case .homeCourse:
            if let course = values.homeCourse { return "Home course, \(course.displayName)." }
            return "No home course for now."
        case .driver:
            if let yards = values.driverYards { return "Driver, \(yards) yards." }
            return "No problem, I'll estimate it from your handicap."
        case .miss:
            if let miss = values.typicalMiss { return "Typical miss, \(spokenMiss(miss))." }
            return "Okay, I'll leave that for now."
        case .games:
            guard let games = values.favoriteGames else { return "Okay, I'll keep the usual games." }
            if games.isEmpty { return "No favorites yet." }
            return "\(joinList(games.map(\.displayName)))."
        }
    }

    /// The final review, read aloud.
    public static func reviewSpeech(_ values: VoiceSetupValues) -> String {
        var parts = ["Here's what I have."]
        for field in VoiceSetupField.allCases {
            parts.append("\(field.label): \(values.spokenValue(field)).")
        }
        parts.append("Say save if that's right, or say change and a field name.")
        return parts.joined(separator: " ")
    }

    // MARK: Small helpers shared with the parser and the screen

    public static func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// "AB12" -> "A B 1 2", so the speech engine reads it one character at a time.
    public static func spelledOut(_ text: String) -> String {
        text.map { String($0) }.joined(separator: " ")
    }

    /// "Nassau", "Nassau and Skins", "Nassau, Skins and Wolf".
    public static func joinList(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    public static func spokenRange(_ range: HandicapRange) -> String {
        switch range {
        case .zeroToFive: return "0 to 5"
        case .sixToTen: return "6 to 10"
        case .elevenToFifteen: return "11 to 15"
        case .sixteenToTwenty: return "16 to 20"
        case .twentyOnePlus: return "21 and up"
        case .justGettingStarted: return "just getting started"
        }
    }

    public static func spokenMiss(_ miss: TypicalMiss) -> String {
        miss == .straight ? "pretty straight" : miss.rawValue
    }
}
