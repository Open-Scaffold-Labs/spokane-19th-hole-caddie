import Foundation

/// What one spoken answer turned into.
public enum VoiceSetupParse<Value: Equatable & Sendable>: Equatable, Sendable {
    case value(Value)
    case skipped
    case notUnderstood
}

/// Pulls a clean value out of a spoken answer, one function per field. Pure text in, value out: no speech engine,
/// no UI. Home courses can only ever be one of the four City of Spokane courses.
public enum VoiceSetupParser {
    // MARK: Text helpers

    /// Lowercase words separated by single spaces. Apostrophes vanish ("don't" -> "dont"), a "+" becomes "plus", and a
    /// period survives only between digits ("12.4").
    public static func normalize(_ text: String) -> String {
        let chars = Array(text.lowercased())
        var out = ""
        for (index, ch) in chars.enumerated() {
            if ch == "'" || ch == "\u{2019}" || ch == "\u{2018}" { continue }
            if ch.isLetter || ch.isNumber {
                out.append(ch)
            } else if ch == ".", index > 0, index + 1 < chars.count, chars[index - 1].isNumber, chars[index + 1].isNumber {
                out.append(".")
            } else if ch == "+" {
                out.append(" plus ")
            } else {
                out.append(" ")
            }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    static func words(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    /// Index of the first place `phrase` appears inside `tokens` as consecutive words.
    static func find(_ phrase: [String], in tokens: [String]) -> Int? {
        guard !phrase.isEmpty, tokens.count >= phrase.count else { return nil }
        for start in 0...(tokens.count - phrase.count) where Array(tokens[start..<(start + phrase.count)]) == phrase {
            return start
        }
        return nil
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[y.count]
    }

    // MARK: Skip

    static let skipExact: Set<String> = [
        "skip", "skip it", "skip this", "skip that", "skip this one", "skip question", "skip the question", "next", "next question",
        "pass on that", "none", "no", "nope", "nah", "nothing", "not sure", "im not sure", "i dont know", "dont know", "no idea",
        "not yet", "later", "no thanks", "no thank you", "i have none", "i dont have one", "dont have one", "i dont have it",
        "dont have it", "i do not have one", "no pass", "no pass id", "no id", "no home course", "no handicap",
    ]

    /// "skip", "none", "I don't have one", "not sure".
    public static func isSkip(_ normalized: String) -> Bool {
        if skipExact.contains(normalized) { return true }
        return ["dont have", "do not have", "dont know", "not sure", "no idea"].contains { normalized.contains($0) }
    }

    /// "skip" said on its own, as a command rather than an answer.
    public static func isSkipCommand(_ normalized: String) -> Bool {
        ["skip", "skip it", "skip this", "skip that", "skip this one", "skip question", "skip the question", "next question", "pass on that"].contains(normalized)
    }

    // MARK: Name

    private static let namePrefixes: [[String]] = [
        ["you", "can", "call", "me"], ["they", "call", "me"], ["my", "name", "is"], ["my", "names"], ["the", "name", "is"],
        ["name", "is"], ["call", "me"], ["this", "is"], ["i", "am"], ["im"], ["its"], ["it", "is"], ["hello"], ["hi"], ["hey"],
        ["um"], ["uh"], ["well"], ["so"], ["yes"], ["yeah"],
    ]

    /// "my name is dale raaen" -> "Dale Raaen". Rejects empty answers, digits, and anything longer than four words.
    public static func parseName(_ text: String) -> VoiceSetupParse<String> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        if isSkip(normalized) { return .skipped }
        var original = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var keys = original.map { cleanKey($0) }
        if namePrefixes.contains(keys) { return .notUnderstood }
        var stripped = true
        while stripped {
            stripped = false
            for prefix in namePrefixes where keys.count > prefix.count && Array(keys[0..<prefix.count]) == prefix {
                original.removeFirst(prefix.count)
                keys.removeFirst(prefix.count)
                stripped = true
                break
            }
        }
        while let last = keys.last, ["please", "thanks", "thank", "you", "okay", "ok"].contains(last), keys.count > 1 {
            keys.removeLast()
            original.removeLast()
        }
        let pieces = original.compactMap { token -> String? in
            let cleaned = token.filter { $0.isLetter || $0 == "'" || $0 == "-" || $0 == "\u{2019}" }
            let letters = cleaned.filter { $0.isLetter }
            return letters.isEmpty ? nil : cleaned
        }
        let hasDigit = original.contains { word in word.contains { character in character.isNumber } }
        guard !pieces.isEmpty, pieces.count <= 4, !hasDigit else { return .notUnderstood }
        let name = pieces.map(titleCase).joined(separator: " ")
        return .value(String(name.prefix(GolferProfile.nameLimit)))
    }

    private static func cleanKey(_ token: String) -> String {
        normalize(token).replacingOccurrences(of: " ", with: "")
    }

    private static func titleCase(_ word: String) -> String {
        var out = ""
        var capitalizeNext = true
        for ch in word {
            if ch == "'" || ch == "-" || ch == "\u{2019}" {
                out.append(ch)
                capitalizeNext = true
            } else if capitalizeNext {
                out += String(ch).uppercased()
                capitalizeNext = false
            } else {
                out += String(ch).lowercased()
            }
        }
        return out
    }

    // MARK: Pass ID

    private static let passOnes: [String: String] = [
        "zero": "0", "oh": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "nine": "9",
    ]
    private static let passTeens: [String: String] = [
        "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16",
        "seventeen": "17", "eighteen": "18", "nineteen": "19",
    ]
    private static let passTens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let passFiller: Set<String> = [
        "my", "pass", "id", "is", "its", "it", "number", "num", "the", "uh", "um", "spokane", "course", "card", "here", "okay", "ok",
        "so", "well", "please", "read", "as", "for", "yes", "yeah", "i", "and", "dash", "hyphen", "to", "of", "an", "that", "this",
        "hundred", "thousand",
    ]
    public static let minimumPassIDLength = 3

    /// "my pass is one two three double five" -> "12355". Letters and numbers only, uppercased, at most 24 characters.
    public static func parsePassID(_ text: String) -> VoiceSetupParse<String> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        if isSkip(normalized) { return .skipped }
        let tokens = normalized.split(separator: " ").map(String.init)
        var out = ""
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token == "double" || token == "triple" {
                if index + 1 < tokens.count, let piece = singleCharacter(tokens[index + 1]) {
                    out += String(repeating: piece, count: token == "double" ? 2 : 3)
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if passFiller.contains(token) { index += 1; continue }
            if let ten = passTens[token] {
                if index + 1 < tokens.count, let one = passOnes[tokens[index + 1]], one != "0" {
                    out += String(ten + (Int(one) ?? 0))
                    index += 2
                } else {
                    out += String(ten)
                    index += 1
                }
                continue
            }
            if let digit = passOnes[token] { out += digit }
            else if let teen = passTeens[token] { out += teen }
            else if token.contains(where: { $0.isNumber }) { out += token.filter { $0.isLetter || $0.isNumber }.uppercased() }
            else if token.count == 1 { out += token.uppercased() }
            index += 1
        }
        guard out.count >= minimumPassIDLength else { return .notUnderstood }
        return .value(String(out.prefix(GolferProfile.passIDLimit)))
    }

    private static func singleCharacter(_ token: String) -> String? {
        if let digit = passOnes[token] { return digit }
        if token.count == 1, token.first?.isLetter == true || token.first?.isNumber == true { return token.uppercased() }
        return nil
    }

    // MARK: Handicap

    private static let beginnerPhrases = [
        "just getting started", "getting started", "just started", "just starting", "starting out", "beginner", "new to golf",
        "never played", "brand new", "first time", "no handicap yet",
    ]
    public static let handicapTenthsRange = -100...540

    /// "twelve point four", "12.4", "scratch", "plus two", "single digit", "just getting started".
    public static func parseHandicap(_ text: String) -> VoiceSetupParse<VoiceHandicap> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        if beginnerPhrases.contains(where: { normalized.contains($0) }) {
            return .value(VoiceHandicap(tenths: nil, range: .justGettingStarted))
        }
        let tokens = normalized.split(separator: " ").map(String.init)
        if tokens.contains("scratch") { return .value(VoiceHandicap(tenths: 0)) }
        if normalized.contains("single digit") || normalized.contains("single figure") {
            return .value(VoiceHandicap(tenths: nil, range: .sixToTen))
        }
        if let plus = tokens.firstIndex(of: "plus") {
            guard let tenths = spokenTenths(Array(tokens[(plus + 1)...])), tenths >= 0, tenths <= 100 else { return .notUnderstood }
            return .value(VoiceHandicap(tenths: -tenths))
        }
        if isSkip(normalized) { return .skipped }
        guard let tenths = spokenTenths(tokens), handicapTenthsRange.contains(tenths) else { return .notUnderstood }
        return .value(VoiceHandicap(tenths: tenths))
    }

    /// The first number in the words, in tenths: "twelve point four" -> 124, "14" -> 140, "12.4" -> 124.
    static func spokenTenths(_ tokens: [String]) -> Int? {
        for token in tokens where token.contains(".") {
            if let value = Double(token) { return Int((value * 10).rounded()) }
        }
        if let point = tokens.firstIndex(where: { $0 == "point" || $0 == "dot" }) {
            let whole = numberRun(endingAt: point - 1, in: tokens).flatMap { NumberWords.values(in: $0).last }
            guard let whole, point + 1 < tokens.count, let digit = NumberWords.smallValue(tokens[point + 1]), digit <= 9 else { return nil }
            return whole * 10 + digit
        }
        guard let run = firstNumberRun(in: tokens), let first = NumberWords.values(in: run.words).first else { return nil }
        var tenths = first * 10
        let after = run.end + 1
        if after + 2 < tokens.count, tokens[after] == "and", tokens[after + 1] == "a", tokens[after + 2] == "half" { tenths += 5 }
        return tenths
    }

    /// The words of a number that ends at `end`, reading backwards while they are number words.
    private static func numberRun(endingAt end: Int, in tokens: [String]) -> [String]? {
        guard end >= 0, end < tokens.count else { return nil }
        var start = end
        while start - 1 >= 0, NumberWords.isNumberWord(tokens[start - 1]) { start -= 1 }
        guard NumberWords.isNumberWord(tokens[end]) else { return nil }
        return Array(tokens[start...end])
    }

    private static func firstNumberRun(in tokens: [String]) -> (words: [String], end: Int)? {
        guard let start = tokens.firstIndex(where: { NumberWords.isNumberWord($0) }) else { return nil }
        var end = start
        while end + 1 < tokens.count, NumberWords.isNumberWord(tokens[end + 1]) { end += 1 }
        return (Array(tokens[start...end]), end)
    }

    // MARK: Home course

    private static let courseFiller: Set<String> = [
        "i", "play", "played", "playing", "at", "the", "my", "home", "course", "golf", "is", "its", "it", "usually", "mostly",
        "mainly", "most", "often", "always", "well", "um", "uh", "go", "to", "think", "probably", "would", "say", "a", "of", "city",
        "spokane", "municipal", "club", "that", "be", "pretty", "much", "like", "yeah", "yes",
    ]
    private static let courseAliases: [(alias: String, course: SpokaneCourse)] = [
        ("downriver", .downriver), ("esmeralda", .esmeralda), ("indiancanyon", .indianCanyon), ("creekatqualchan", .creekAtQualchan),
        ("creekqualchan", .creekAtQualchan), ("qualchancreek", .creekAtQualchan), ("qualchan", .creekAtQualchan),
        ("kwalchan", .creekAtQualchan), ("creek", .creekAtQualchan),
    ]

    /// Only the four City courses. "Downriver", "down river", "Esmerelda", "Qualchan", "the Creek" and close misrecognitions
    /// match; any other course name is not understood.
    public static func parseHomeCourse(_ text: String) -> VoiceSetupParse<SpokaneCourse> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        let remainder = normalized.split(separator: " ").map(String.init).filter { !courseFiller.contains($0) }
        if remainder.isEmpty { return isSkip(normalized) ? .skipped : .notUnderstood }
        let joined = remainder.joined()
        var best: (distance: Int, course: SpokaneCourse)?
        for (alias, course) in courseAliases {
            let allowed = alias.count >= 8 ? 2 : 0
            let distance = levenshtein(joined, alias)
            if distance <= allowed, best == nil || distance < best!.distance { best = (distance, course) }
        }
        if let best, (try? SpokaneCourseAllowlist.validateCourseID(best.course.rawValue, for: .round)) != nil { return .value(best.course) }
        return isSkip(normalized) ? .skipped : .notUnderstood
    }

    // MARK: Driver

    public static let heardDriverRange = 50...500

    /// "two fifty", "250 yards", "about two hundred thirty" -> yards, kept inside the bag builder's driver range.
    public static func parseDriver(_ text: String) -> VoiceSetupParse<Int> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        let tokens = normalized.split(separator: " ").map(String.init).filter { $0 != "and" }
        if let run = firstNumberRun(in: tokens), let yards = NumberWords.values(in: run.words).first, heardDriverRange.contains(yards) {
            return .value(min(max(yards, DefaultBagBuilder.driverRange.lowerBound), DefaultBagBuilder.driverRange.upperBound))
        }
        return isSkip(normalized) ? .skipped : .notUnderstood
    }

    // MARK: Typical miss

    private static let missPhrases: [(phrase: [String], miss: TypicalMiss)] = [
        (["slice"], .right), (["slices"], .right), (["fade"], .right), (["fades"], .right), (["push"], .right), (["pushes"], .right),
        (["right"], .right), (["hook"], .left), (["hooks"], .left), (["draw"], .left), (["pull"], .left), (["pulls"], .left),
        (["left"], .left), (["short"], .short), (["long"], .long), (["over", "the", "green"], .long), (["past", "the", "green"], .long),
        (["straight"], .straight), (["down", "the", "middle"], .straight), (["dont", "miss"], .straight), (["rarely", "miss"], .straight),
    ]

    /// "I slice it" -> right, "hook" -> left. When two are named, the first one wins.
    public static func parseMiss(_ text: String) -> VoiceSetupParse<TypicalMiss> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        let tokens = normalized.split(separator: " ").map(String.init)
        var best: (index: Int, miss: TypicalMiss)?
        for (phrase, miss) in missPhrases {
            if let index = find(phrase, in: tokens), best == nil || index < best!.index { best = (index, miss) }
        }
        if let best { return .value(best.miss) }
        return isSkip(normalized) ? .skipped : .notUnderstood
    }

    // MARK: Favorite games

    private static let gamePhrases: [(phrase: [String], kind: GameKind)] = [
        (["nassau"], .nassau), (["nassaus"], .nassau), (["nasau"], .nassau), (["nassaw"], .nassau),
        (["skins"], .skins), (["skin"], .skins),
        (["match"], .matchPlay), (["matchplay"], .matchPlay),
        (["stableford"], .stableford), (["stable", "ford"], .stableford), (["stapleford"], .stableford),
        (["best", "ball"], .bestBall), (["bestball"], .bestBall), (["better", "ball"], .bestBall),
        (["wolf"], .wolf), (["wolves"], .wolf),
    ]
    private static let noGamesExact: Set<String> = [
        "none", "no", "nope", "nothing", "no games", "none of them", "i dont play games", "i dont play any", "no favorites",
        "i dont have any", "dont have any", "no favorite games", "none of those",
    ]

    /// "Nassau and skins", "wolf", "all of them". "none" gives an empty list; "skip" keeps the usual games.
    public static func parseGames(_ text: String) -> VoiceSetupParse<[GameKind]> {
        let normalized = normalize(text)
        if normalized.isEmpty { return .notUnderstood }
        let tokens = normalized.split(separator: " ").map(String.init)
        var found = Set<GameKind>()
        for (phrase, kind) in gamePhrases where find(phrase, in: tokens) != nil { found.insert(kind) }
        if found.isEmpty, tokens.contains("all") || tokens.contains("everything") { found = Set(GameKind.allCases) }
        if !found.isEmpty { return .value(GameKind.allCases.filter { found.contains($0) }) }
        if noGamesExact.contains(normalized) { return .value([]) }
        return isSkip(normalized) ? .skipped : .notUnderstood
    }
}
