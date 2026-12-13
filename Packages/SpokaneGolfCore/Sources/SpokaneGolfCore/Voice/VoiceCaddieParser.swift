import Foundation

/// Stage A of the voice parser: a deterministic golf-domain lexicon and grammar. Foundation only, no audio and no network.
/// It never guesses: a relative score with no published par becomes a question, and a bare number is flagged as a guess.
public struct VoiceCaddieParser: Sendable {
    public init() {}

    // MARK: Tokens

    enum Tok: Equatable {
        case word(String)
        case comma
        case club(Club)
        case num(Int)
    }

    public func parse(_ transcript: String, context: VoiceContext = VoiceContext()) -> ParseOutcome {
        var tokens = Self.tokenize(transcript)
        let normalized = Self.render(tokens)
        func outcome(_ command: ParsedVoiceCommand, _ confidence: Double, question: VoiceQuestion? = nil, warnings: [String] = []) -> ParseOutcome {
            ParseOutcome(command: command, confidence: confidence, needsQuestion: question, warnings: warnings, normalizedTranscript: normalized)
        }
        guard !tokens.isEmpty else { return outcome(.unknown(transcript: transcript), 0) }
        let words = tokens.compactMap { token -> String? in if case let .word(w) = token { return w } else { return nil } }
        let joined = words.joined(separator: " ")

        // 1. Simple commands.
        if let command = Self.simpleCommand(tokens: tokens, joined: joined, hasClubOrNumber: tokens.contains { if case .club = $0 { return true }; if case .num = $0 { return true }; return false }) {
            return outcome(command, 0.95)
        }
        if let first = words.first, first == "note", let note = Self.noteText(from: transcript) {
            return outcome(.note(note), 0.95)
        }

        // 2. Answer to a question we just asked.
        if let answered = Self.answerPending(tokens: tokens, joined: joined, context: context) {
            return outcome(answered.command, answered.confidence, warnings: answered.warnings)
        }

        // 3. Onboarding sentence.
        if context.intent == .onboarding || Self.looksLikeOnboarding(joined: joined, tokens: tokens) {
            let intake = Self.onboardingIntake(tokens: tokens, joined: joined, forced: context.intent == .onboarding)
            if intake.filledSlotCount == 0 { return outcome(.unknown(transcript: transcript), 0.1) }
            return outcome(.onboarding(intake), min(0.97, 0.35 + 0.15 * Double(intake.filledSlotCount)))
        }

        // 4. Spoken hole number ("hole four, par") changes the hole for the rest of the sentence.
        var hole = context.currentHole
        if let (spoken, rest) = Self.leadingHole(tokens) {
            hole = spoken
            tokens = rest
            if rest.isEmpty { return outcome(.setHole(spoken), 0.95) }
        }

        if let change = Self.editClub(tokens: tokens) { return outcome(.editLastClub(change), 0.9) }

        if let query = Self.query(tokens: tokens, joined: joined) { return outcome(.query(query), 0.95) }

        let facts = Facts(tokens: tokens)

        // 5. A club wins: the sentence is a shot.
        if facts.club != nil {
            return Self.shotOutcome(facts: facts, hole: hole, normalized: normalized)
        }
        // 6. Hole result.
        if facts.hasHoleSignal {
            return Self.holeOutcome(facts: facts, hole: hole, context: context, normalized: normalized)
        }
        // 7a. A penalty or a result with no club ("water ball, drop, penalty stroke").
        if facts.penalty > 0 || facts.resultLie != nil {
            return Self.shotOutcome(facts: facts, hole: hole, normalized: normalized)
        }
        // 7b. A putt with only feet ("twelve footer, burned the edge").
        if facts.feet != nil {
            var forced = facts
            forced.club = .putter
            return Self.shotOutcome(facts: forced, hole: hole, normalized: normalized)
        }
        return outcome(.unknown(transcript: transcript), 0)
    }

    // MARK: Tokenizing

    static func tokenize(_ transcript: String) -> [Tok] {
        var text = transcript.lowercased()
        text = text.replacingOccurrences(of: "\u{2019}", with: "'")
        var cleaned = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case ",", ".", ";", ":", "?", "!": cleaned += " , "
            case "-", "\u{2013}", "\u{2014}", "/": cleaned += " "
            default:
                if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "'" || scalar == " " {
                    cleaned.unicodeScalars.append(scalar)
                } else {
                    cleaned += " "
                }
            }
        }
        var raw = cleaned.split(whereSeparator: { $0 == " " }).map(String.init)
        raw = raw.map { $0.replacingOccurrences(of: "'", with: "") == "im" ? "im" : $0 }
        // Fillers and the wake word never carry meaning.
        let fillers: Set<String> = ["um", "uh", "umm", "uhh", "okay", "ok", "so", "well", "yeah", "please", "hey", "spokane", "and", "like", "just", "actually"]
        raw = raw.filter { !fillers.contains($0) }
        raw = applyHomophones(raw)
        raw = raw.map { NumberWords.cardinal(forOrdinal: $0) ?? $0 }
        raw = mergeHoleInOne(raw)

        // Clubs first, so "seven iron" is a club and not a number.
        let withClubs = extractClubs(raw)
        // Then number runs.
        var result: [Tok] = []
        var run: [String] = []
        func flush() {
            if !run.isEmpty {
                result.append(contentsOf: NumberWords.values(in: run).map { .num($0) })
                run = []
            }
        }
        var i = 0
        while i < withClubs.count {
            switch withClubs[i] {
            case .comma:
                flush()
                result.append(.comma)
            case let .club(club):
                flush()
                result.append(.club(club))
            case .num(let n):
                flush()
                result.append(.num(n))
            case let .word(word):
                let startsHundred = word == "a" && i + 1 < withClubs.count && withClubs[i + 1] == .word("hundred")
                if NumberWords.isNumberWord(word) || startsHundred {
                    run.append(word)
                } else {
                    flush()
                    result.append(.word(word))
                }
            }
            i += 1
        }
        flush()
        // Drop leading, trailing and doubled commas.
        var cleanedTokens: [Tok] = []
        for token in result {
            if token == .comma, cleanedTokens.isEmpty || cleanedTokens.last == .comma { continue }
            cleanedTokens.append(token)
        }
        while cleanedTokens.last == .comma { cleanedTokens.removeLast() }
        return cleanedTokens
    }

    private static func applyHomophones(_ words: [String]) -> [String] {
        let pairs: [(String, String, String)] = [
            ("pee", "dub", "pw"), ("pea", "dub", "pw"), ("p", "dub", "pw"), ("p", "w", "pw"),
            ("ess", "dub", "sw"), ("s", "dub", "sw"), ("s", "w", "sw"),
            ("l", "w", "lw"), ("g", "w", "gw"), ("eye", "ron", "iron"), ("eye", "iron", "iron"),
        ]
        var out: [String] = []
        var i = 0
        outer: while i < words.count {
            let w = words[i]
            if i + 1 < words.count {
                for (first, second, replacement) in pairs where w == first && words[i + 1] == second {
                    out.append(replacement)
                    i += 2
                    continue outer
                }
            }
            switch w {
            case "eyeron", "irons": out.append("iron")
            case "sandy", "sandwedge": out.append(contentsOf: ["sand", "wedge"])
            default: out.append(w)
            }
            i += 1
        }
        return out
    }

    /// "hole in one" becomes the single word "ace" so the "hole" and "one" are not read as a hole number.
    private static func mergeHoleInOne(_ words: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < words.count {
            if words[i] == "hole", i + 2 < words.count, words[i + 1] == "in", words[i + 2] == "one" || words[i + 2] == "1" {
                out.append("ace"); i += 3
            } else {
                out.append(words[i]); i += 1
            }
        }
        return out
    }

    private static func extractClubs(_ words: [String]) -> [Tok] {
        var out: [Tok] = []
        var i = 0
        func at(_ k: Int) -> String? { k < words.count ? words[k] : nil }
        while i < words.count {
            let w = words[i]
            if w == "," { out.append(.comma); i += 1; continue }
            // Compact forms: 7i, 3w, 5h
            if w.count == 2, let first = w.first, first.isNumber, let last = w.last, let n = Int(String(first)) {
                if last == "i", let club = ironClub(n) { out.append(.club(club)); i += 1; continue }
                if last == "w", let club = woodClub(n) { out.append(.club(club)); i += 1; continue }
                if last == "h", let club = hybridClub(n) { out.append(.club(club)); i += 1; continue }
            }
            switch w {
            case "driver": out.append(.club(.driver)); i += 1; continue
            case "putter": out.append(.club(.putter)); i += 1; continue
            case "pw": out.append(.club(.pitchingWedge)); i += 1; continue
            case "gw", "aw": out.append(.club(.gapWedge)); i += 1; continue
            case "sw": out.append(.club(.sandWedge)); i += 1; continue
            case "lw": out.append(.club(.lobWedge)); i += 1; continue
            case "pitching" where at(i + 1) == "wedge": out.append(.club(.pitchingWedge)); i += 2; continue
            case "pitching": out.append(.club(.pitchingWedge)); i += 1; continue
            case "gap" where at(i + 1) == "wedge": out.append(.club(.gapWedge)); i += 2; continue
            case "gap": out.append(.club(.gapWedge)); i += 1; continue
            case "approach" where at(i + 1) == "wedge": out.append(.club(.gapWedge)); i += 2; continue
            case "sand" where at(i + 1) == "wedge": out.append(.club(.sandWedge)); i += 2; continue
            case "lob" where at(i + 1) == "wedge": out.append(.club(.lobWedge)); i += 2; continue
            case "lob": out.append(.club(.lobWedge)); i += 1; continue
            case "hybrid", "rescue": out.append(.club(.hybrid4)); i += 1; continue
            case "wedge": out.append(.club(.sandWedge)); i += 1; continue
            case "fairway" where at(i + 1) == "wood": out.append(.club(.wood3)); i += 2; continue
            default: break
            }
            // "<number> iron|wood|metal|hybrid|degree"
            if let n = NumberWords.smallValue(w) ?? tensValue(w), let kind = at(i + 1) {
                switch kind {
                case "iron", "irons":
                    if let club = ironClub(n) { out.append(.club(club)); i += 2; continue }
                case "wood", "woods", "metal":
                    if n == 1 { out.append(.club(.driver)); i += 2; continue }
                    if let club = woodClub(n) { out.append(.club(club)); i += 2; continue }
                case "hybrid", "rescue", "hy":
                    if let club = hybridClub(n) { out.append(.club(club)); i += 2; continue }
                case "degree", "degrees":
                    if let club = wedgeClub(degrees: n) { out.append(.club(club)); i += 2; continue }
                default: break
                }
            }
            // Two-word degree: "fifty six degree"
            if let tensWord = tensValue(w), let ones = at(i + 1).flatMap(NumberWords.smallValue), ones > 0, ones < 10,
               let kind = at(i + 2), kind == "degree" || kind == "degrees", let club = wedgeClub(degrees: tensWord + ones) {
                out.append(.club(club)); i += 3; continue
            }
            out.append(.word(w))
            i += 1
        }
        return out
    }

    private static func tensValue(_ word: String) -> Int? {
        let map = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60]
        return map[word]
    }

    private static func ironClub(_ n: Int) -> Club? {
        switch n { case 3: return .iron3; case 4: return .iron4; case 5: return .iron5; case 6: return .iron6
        case 7: return .iron7; case 8: return .iron8; case 9: return .iron9; default: return nil }
    }
    private static func woodClub(_ n: Int) -> Club? {
        switch n { case 1: return .driver; case 3, 4: return .wood3; case 5: return .wood5; case 7: return .wood7; default: return nil }
    }
    private static func hybridClub(_ n: Int) -> Club? {
        switch n { case 2, 3: return .hybrid3; case 4: return .hybrid4; case 5: return .hybrid5; case 6, 7: return .hybrid6; default: return nil }
    }
    private static func wedgeClub(degrees: Int) -> Club? {
        switch degrees {
        case 44...48: return .pitchingWedge
        case 50...53: return .gapWedge
        case 54...57: return .sandWedge
        case 58...64: return .lobWedge
        default: return nil
        }
    }

    private static func render(_ tokens: [Tok]) -> String {
        tokens.map { token -> String in
            switch token {
            case let .word(w): return w
            case .comma: return ","
            case let .club(c): return c.shortName
            case let .num(n): return String(n)
            }
        }.joined(separator: " ").replacingOccurrences(of: " ,", with: ",")
    }

    // MARK: Simple commands

    private static func simpleCommand(tokens: [Tok], joined: String, hasClubOrNumber: Bool) -> ParsedVoiceCommand? {
        let undoPhrases = ["undo", "undo that", "undo last shot", "undo last", "undo the last shot", "undo last entry", "scratch that", "take that back", "delete that", "delete last shot", "remove last shot"]
        if undoPhrases.contains(joined), !hasClubOrNumber { return .undo }
        if joined == "redo" || joined == "redo that" || joined == "put it back" { return .redo }
        if joined == "next hole" || joined == "on to the next hole" || joined == "moving on" || joined == "next" || joined == "on to the next" { return .nextHole }
        if joined.contains("competition mode") {
            if joined.contains(" off") || joined.hasSuffix("off") || joined.contains("turn off") || joined.contains("disable") { return .setCompetitionMode(false) }
            if joined.contains(" on") || joined.hasSuffix("on") || joined.contains("turn on") || joined.contains("enable") || joined.contains("start") { return .setCompetitionMode(true) }
        }
        return nil
    }

    private static func noteText(from transcript: String) -> String? {
        let lower = transcript.lowercased()
        guard let range = lower.range(of: "note") else { return nil }
        let offset = lower.distance(from: lower.startIndex, to: range.upperBound)
        let index = transcript.index(transcript.startIndex, offsetBy: offset)
        let text = transcript[index...].trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-").union(.whitespacesAndNewlines))
        guard !text.isEmpty else { return nil }
        return String(text.prefix(140))
    }

    // MARK: Hole and club commands

    /// "hole four ...", "on hole 7", "go to hole twelve", "now on hole 9". Returns the hole and the tokens after it.
    private static func leadingHole(_ tokens: [Tok]) -> (Int, [Tok])? {
        var i = 0
        let lead: Set<String> = ["on", "now", "were", "we're", "go", "to", "going", "move", "im", "i'm", "at", "we", "are"]
        while i < tokens.count, case let .word(w) = tokens[i], lead.contains(w) { i += 1 }
        guard i + 1 < tokens.count, tokens[i] == .word("hole"), case let .num(n) = tokens[i + 1], ScoreRules.holeRange.contains(n) else { return nil }
        var rest = Array(tokens[(i + 2)...])
        if rest.first == .comma { rest.removeFirst() }
        return (n, rest)
    }

    private static func editClub(tokens: [Tok]) -> Club? {
        guard tokens.count >= 2 else { return nil }
        let words = tokens.compactMap { token -> String? in if case let .word(w) = token { return w } else { return nil } }
        let joined = words.joined(separator: " ")
        let triggers = ["change club", "change the club", "make that", "that was a", "it was a", "it was an", "switch club", "change it"]
        guard triggers.contains(where: { joined.hasPrefix($0) }) else { return nil }
        for token in tokens { if case let .club(c) = token { return c } }
        return nil
    }

    private static func query(tokens: [Tok], joined: String) -> VoiceQuery? {
        let hasClub = tokens.contains { if case .club = $0 { return true } else { return false } }
        if joined.contains("what club") || joined.contains("which club") || joined.contains("club should") || joined.contains("what should i hit") { return .clubSuggestion }
        if joined.contains("what hole") || joined.contains("which hole") { return .whichHole }
        if joined == "repeat" || joined.contains("say that again") || joined.contains("repeat that") { return .repeatLast }
        if !hasClub {
            let distancePhrases = ["at my ball", "how far", "yardage", "distance", "how many yards", "what's the number", "whats the number", "front center back", "to the pin", "to the flag"]
            let hasNumber = tokens.contains { if case .num = $0 { return true } else { return false } }
            if !hasNumber, distancePhrases.contains(where: { joined.contains($0) }) { return .distanceToPin }
        }
        return nil
    }

    // MARK: Pending-question answers

    private static func answerPending(tokens: [Tok], joined: String, context: VoiceContext) -> (command: ParsedVoiceCommand, confidence: Double, warnings: [String])? {
        guard let pending = context.pendingQuestion else { return nil }
        let numbers = tokens.compactMap { token -> Int? in if case let .num(n) = token { return n } else { return nil } }
        guard numbers.count == 1, let n = numbers.first else { return nil }
        let hasOtherClub = tokens.contains { if case .club = $0 { return true } else { return false } }
        guard !hasOtherClub else { return nil }
        switch pending {
        case let .needsPar(hole), let .checkStrokes(hole):
            guard ScoreRules.strokeRange.contains(n) else { return nil }
            var draft = context.pendingHole ?? HoleDraft(hole: hole)
            draft.hole = hole
            draft.strokes = n
            draft.relativeToPar = nil
            return (.holeResult(draft), 0.95, [])
        case .distanceMeaning:
            guard var shot = context.pendingShot else { return nil }
            let pinWords = ["pin", "out", "flag", "to", "away", "hole"]
            let hitWords = ["hit", "carried", "carry", "went", "flew", "long", "length"]
            if pinWords.contains(where: { joined.contains($0) }) && !hitWords.contains(where: { joined.contains($0) }) {
                shot.yardsToPinBefore = n; shot.shotLengthYards = nil
            } else if hitWords.contains(where: { joined.contains($0) }) {
                shot.shotLengthYards = n; shot.yardsToPinBefore = nil
            } else if joined.isEmpty || joined == "yards" {
                return nil
            } else {
                return nil
            }
            shot.distanceIsGuess = false
            return (.shot(shot), 0.9, [])
        }
    }

    // MARK: Onboarding

    private static let courseNames: [(String, SpokaneCourse)] = [
        ("downriver", .downriver), ("down river", .downriver), ("esmeralda", .esmeralda), ("indian canyon", .indianCanyon),
        ("creek at qualchan", .creekAtQualchan), ("qualchan", .creekAtQualchan), ("the creek", .creekAtQualchan),
    ]

    private static func course(in joined: String) -> SpokaneCourse? {
        courseNames.first { joined.contains($0.0) }?.1
    }

    private static func looksLikeOnboarding(joined: String, tokens: [Tok]) -> Bool {
        if joined.contains("handicap") || joined.contains("home course") || joined.contains("just getting started") { return true }
        if course(in: joined) != nil, joined.contains("play") || joined.contains("home") { return true }
        return false
    }

    private static func onboardingIntake(tokens: [Tok], joined: String, forced: Bool) -> OnboardingIntake {
        var intake = OnboardingIntake()
        // Handicap: a number next to the word "handicap", "scratch", "single digit", or "just getting started".
        if let hIndex = tokens.firstIndex(of: .word("handicap")) {
            var found: Int?
            // "14 handicap", "handicap 14", "handicap of 14", "handicap is 14".
            var candidates: [Int] = [hIndex - 1, hIndex + 1]
            if hIndex + 2 < tokens.count, case let .word(link) = tokens[hIndex + 1], ["of", "is", "at", "about"].contains(link) { candidates.append(hIndex + 2) }
            for k in candidates where tokens.indices.contains(k) {
                if case let .num(n) = tokens[k], (0...54).contains(n) { found = n; break }
            }
            if let found { intake.handicap = found; intake.handicapRange = HandicapRange(handicap: found) }
        }
        if intake.handicapRange == nil {
            if joined.contains("scratch") { intake.handicap = 0; intake.handicapRange = .zeroToFive }
            else if joined.contains("single digit") || joined.contains("single figure") { intake.handicap = 8; intake.handicapRange = .sixToTen }
            else if ["getting started", "just started", "beginner", "new to golf", "never played", "brand new"].contains(where: { joined.contains($0) }) {
                intake.handicapRange = .justGettingStarted
            }
        }
        intake.course = course(in: joined)
        // Driver: the first plausible number within a few tokens of "driver" or "drive".
        for (index, token) in tokens.enumerated() {
            let isDriver: Bool
            switch token {
            case .club(.driver): isDriver = true
            case let .word(w): isDriver = w == "drive" || w == "drives" || w == "drove"
            default: isDriver = false
            }
            guard isDriver else { continue }
            let window = tokens[(index + 1)..<min(tokens.count, index + 5)]
            if let n = window.compactMap({ t -> Int? in if case let .num(v) = t { return v } else { return nil } }).first(where: { Club.driver.plausibleYards.contains($0) }) {
                intake.driverYards = n
                break
            }
            let before = tokens[max(0, index - 3)..<index]
            if let n = before.compactMap({ t -> Int? in if case let .num(v) = t { return v } else { return nil } }).first(where: { Club.driver.plausibleYards.contains($0) }) {
                intake.driverYards = n
                break
            }
        }
        // Typical miss.
        let missTriggers = ["miss", "misses", "missed", "usually", "typically", "slice", "hook", "fade", "draw", "push", "pull"]
        let hasTrigger = missTriggers.contains { joined.contains($0) }
        if hasTrigger || forced {
            if joined.contains("slice") || joined.contains("fade") || joined.contains("push") { intake.typicalMiss = .right }
            else if joined.contains("hook") || joined.contains("pull") { intake.typicalMiss = .left }
            let words = tokens.compactMap { t -> String? in if case let .word(w) = t { return w } else { return nil } }
            if let index = words.lastIndex(where: { ["left", "right", "short", "long", "straight"].contains($0) }) {
                switch words[index] {
                case "left": intake.typicalMiss = .left
                case "right": intake.typicalMiss = .right
                case "short": intake.typicalMiss = .short
                case "long": intake.typicalMiss = .long
                default: intake.typicalMiss = .straight
                }
            }
        }
        return intake
    }

    // MARK: Facts shared by shot and hole parsing

    struct Facts {
        var club: Club?
        var yardsToPin: Int?
        var shotLength: Int?
        var bareNumber: Int?
        var feet: Int?
        var resultLie: LieType?
        var startLie: LieType?
        var miss: MissDirection?
        var penalty: Int = 0
        var outOfBounds = false
        var relative: Int?
        var explicitStrokes: Int?
        var putts: Int?
        var gir: GIRValue = .unknown
        var hittingNumber: Int?
        var leftoverWords: [String] = []
        var matchedDetails = 0

        var hasHoleSignal: Bool { relative != nil || explicitStrokes != nil || putts != nil || gir != .unknown }

        init(tokens: [Tok]) {
            analyze(tokens)
        }

        private mutating func analyze(_ tokens: [Tok]) {
            let unitFiller: Set<String> = ["yards", "yard", "yds", "yd", "y"]
            let feetWords: Set<String> = ["feet", "foot", "footer", "ft", "feet.", "footers"]
            let pinWords: Set<String> = ["out", "away", "pin", "flag", "hole", "front", "middle", "center", "back"]
            let lengthLead: Set<String> = ["carried", "carry", "hit", "flew", "went", "drove", "ran", "flies", "traveled", "travelled", "rolled", "got"]
            let lieWords: Set<String> = ["fairway", "green", "rough", "bunker", "trees", "tee", "fringe", "cut", "sand", "trap", "water", "hazard"]
            let madeWords: Set<String> = ["made", "took", "had", "got", "scored", "shot", "finished", "ended", "carded", "for", "signed", "wrote"]
            var consumedWords = Set<Int>()
            var depth: MissDirection.Depth?
            var side: MissDirection.Side?
            var sawMissedGreen = false

            func word(_ i: Int) -> String? {
                guard i >= 0, i < tokens.count, case let .word(w) = tokens[i] else { return nil }
                return w
            }
            func nextWord(after i: Int, skipping skip: Set<String> = []) -> (String, Int)? {
                var k = i + 1
                while k < tokens.count {
                    if case let .word(w) = tokens[k] {
                        if skip.contains(w) { k += 1; continue }
                        return (w, k)
                    }
                    return nil
                }
                return nil
            }

            for (i, token) in tokens.enumerated() {
                switch token {
                case let .club(c):
                    if club == nil { club = c }
                case let .num(n):
                    // Unit words that follow.
                    let skipUnits = unitFiller
                    let next = nextWord(after: i, skipping: skipUnits)
                    if let (w, k) = next, feetWords.contains(w) {
                        feet = n; consumedWords.insert(k); matchedDetails += 1
                        continue
                    }
                    if let (w, k) = next, w == "putt" || w == "putts" || w == "putted" || w == "putting" {
                        putts = n; consumedWords.insert(k); matchedDetails += 1
                        continue
                    }
                    if let (w, k) = next, w == "over" || w == "under" {
                        relative = w == "over" ? n : -n; consumedWords.insert(k)
                        if let (p, pk) = nextWord(after: k), p == "par" { consumedWords.insert(pk) }
                        continue
                    }
                    if let (w, k) = next, pinWords.contains(w) {
                        // "165 to the pin" has "to" and "the" in between; plain "165 out" is direct.
                        if w != "hole" || true { yardsToPin = n; consumedWords.insert(k); matchedDetails += 1; continue }
                    }
                    if let (w, _) = next, w == "to" || w == "from" {
                        // "165 to the pin" / "165 to the flag"
                        var k = i + 1
                        var seen: [String] = []
                        while let ww = word(k), seen.count < 4 { seen.append(ww); k += 1; if pinWords.contains(ww) { break } }
                        if seen.contains(where: { pinWords.contains($0) }) {
                            yardsToPin = n; matchedDetails += 1
                            for j in (i + 1)..<k { consumedWords.insert(j) }
                            continue
                        }
                    }
                    // Leading verb: "carried it 270", "hit 165".
                    var back = i - 1
                    var hops = 0
                    while back >= 0, hops < 2, let w = word(back), ["it", "the", "ball", "about", "around", "like"].contains(w) { back -= 1; hops += 1 }
                    if let w = word(back), lengthLead.contains(w), !madeWords.contains(w) || w == "hit" {
                        if w == "got" || w == "shot" { /* fall through to made-words handling below */ }
                        else { shotLength = n; consumedWords.insert(back); matchedDetails += 1; continue }
                    }
                    if let w = word(i - 1), w == "hitting" { hittingNumber = n; consumedWords.insert(i - 1); continue }
                    // "made a five", "took a six", "a five"
                    var madeIndex = i - 1
                    if let w = word(madeIndex), w == "a" || w == "an" { madeIndex -= 1 }
                    if let w = word(madeIndex), madeWords.contains(w) {
                        explicitStrokes = n; consumedWords.insert(madeIndex)
                        if madeIndex < i - 1 { consumedWords.insert(i - 1) }
                        continue
                    }
                    if i == 1, word(0) == "a" { explicitStrokes = n; consumedWords.insert(0); continue }
                    // After a lie word ("fairway, 265"): shot length.
                    var prev = i - 1
                    if prev >= 0, tokens[prev] == .comma { prev -= 1 }
                    if let w = word(prev), lieWords.contains(w) { shotLength = n; matchedDetails += 1; continue }
                    // Bare number.
                    if bareNumber == nil { bareNumber = n }
                case let .word(w):
                    if consumedWords.contains(i) { continue }
                    // Miss and lie words are interpreted below via a second pass; remember the unknowns here.
                    _ = w
                case .comma:
                    break
                }
            }

            // Second pass over words for lies, misses, penalties, relative scores and GIR.
            var i = 0
            while i < tokens.count {
                guard case let .word(w) = tokens[i] else { i += 1; continue }
                if consumedWords.contains(i) { i += 1; continue }
                let n1 = word(i + 1)
                let n2 = word(i + 2)
                var used = 1
                var matchedHere = true
                switch w {
                case "out" where n1 == "of" && n2 == "bounds": resultLie = .outOfBounds; penalty = max(penalty, 1); outOfBounds = true; used = 3; matchedDetails += 1
                case "ob": resultLie = .outOfBounds; penalty = max(penalty, 1); outOfBounds = true; matchedDetails += 1
                case "first" where n1 == "cut": resultLie = .firstCut; used = 2; matchedDetails += 1
                case "fairway": if startLie == nil && word(i - 1) == "from" { startLie = .fairway } else { resultLie = .fairway; matchedDetails += 1 }
                case "rough": if word(i - 1) == "from" { startLie = .rough } else { resultLie = .rough; matchedDetails += 1 }
                case "bunker", "trap", "sand", "bunkers":
                    if word(i - 1) == "from" || (word(i - 1) == "the" && word(i - 2) == "from") { startLie = .bunker } else { resultLie = .bunker; matchedDetails += 1 }
                case "trees", "tree", "woods": resultLie = .trees; matchedDetails += 1
                case "water", "hazard", "penalty":
                    if w == "penalty" && (n1 == "stroke" || n1 == "strokes" || n1 == "area") { used = 2 }
                    if w == "penalty", n1 == "area" { resultLie = .hazard }
                    else if w != "penalty" { resultLie = .hazard }
                    penalty = max(penalty, 1); matchedDetails += 1
                case "drop", "dropped": break
                case "lost": penalty = max(penalty, 1); outOfBounds = true; if n1 == "ball" { used = 2 }; matchedDetails += 1
                case "fringe": resultLie = .fringe; matchedDetails += 1
                case "green":
                    if word(i - 1) == "missed" || word(i - 2) == "missed" || word(i - 3) == "missed" { sawMissedGreen = true } else { resultLie = .green; matchedDetails += 1 }
                case "gir": gir = .yes
                case "missed", "miss", "missing": break
                case "short": depth = .short; matchedDetails += 1
                case "long": depth = .long; matchedDetails += 1
                case "pin" where n1 == "high": depth = .pinHigh; used = 2; matchedDetails += 1
                case "left", "pulled", "hooked", "pull", "hook", "yanked": side = .left; matchedDetails += 1
                case "right", "pushed", "sliced", "push", "slice", "faded": side = .right; matchedDetails += 1
                case "ace": relative = nil; explicitStrokes = 1
                case "albatross": relative = -3
                case "eagle": relative = -2
                case "birdie": relative = -1
                case "bogey": relative = relative ?? 1
                case "double": relative = 2; if n1 == "bogey" { used = 2 }
                case "triple": relative = 3; if n1 == "bogey" { used = 2 }
                case "quadruple", "quad": relative = 4; if n1 == "bogey" { used = 2 }
                case "par":
                    // "par four" describes the hole; a bare "par" is the score.
                    if i + 1 < tokens.count, case .num = tokens[i + 1] { used = 2 } else if !(word(i - 1) == "under" || word(i - 1) == "over") { relative = relative ?? 0 }
                case "putt" where i > 0:
                    // handled with its number; a lone "putt" gives no count
                    break
                case "hit" where n1 == "the" && n2 == "green": gir = .yes; resultLie = nil; used = 3; matchedDetails += 1
                case "hit" where n1 == "green": gir = .yes; used = 2
                case "chip" where n1 == "in": putts = 0; used = 2
                default: matchedHere = false
                }
                if matchedHere { for j in i..<min(i + used, tokens.count) { consumedWords.insert(j) } }
                i += used
            }
            if sawMissedGreen { gir = .no }
            miss = MissDirection.combine(depth: depth, side: side)
            if depth == .pinHigh, side == nil { miss = nil }
            if gir == .yes, resultLie == .green { /* both express the same fact */ }

            // Leftover words become the note and cost a little confidence.
            let known: Set<String> = ["the", "a", "an", "my", "it", "its", "i", "im", "ill", "ive", "was", "were", "is", "to", "of", "at", "on", "in", "into", "from", "up", "off", "out", "over", "under", "hit", "got", "then", "with", "for", "came", "come", "landed", "ended", "finished", "ball", "shot", "about", "around", "nice", "good", "great", "bad", "pretty", "little", "bit", "again", "now", "here", "there", "that", "this", "last", "me", "stroke", "strokes", "penalty", "dropped", "drop", "missed", "miss", "hole", "yards", "yard", "feet", "foot", "footer", "putt", "putts", "pin", "flag", "front", "back", "middle", "center", "pulled", "pushed", "ob", "made", "took", "had", "scored", "high", "away", "side", "slightly", "bit", "way", "too", "ended", "ending", "put", "putting", "putted", "when", "but", "or", "no", "not", "didnt", "gir", "regulation", "in", "reg"]
            for (idx, token) in tokens.enumerated() {
                guard case let .word(w) = token, !consumedWords.contains(idx), !known.contains(w) else { continue }
                let recognized: Set<String> = ["fairway", "rough", "bunker", "trap", "sand", "trees", "tree", "woods", "water", "hazard", "fringe", "green", "short", "long", "left", "right", "pulled", "pushed", "hooked", "sliced", "pull", "push", "hook", "slice", "faded", "yanked", "ace", "albatross", "eagle", "birdie", "bogey", "double", "triple", "quad", "quadruple", "par", "lost", "cut", "first", "tee", "bunkers", "chip", "putt"]
                if recognized.contains(w) { continue }
                leftoverWords.append(w)
            }
        }
    }

    // MARK: Shot

    private static func shotOutcome(facts: Facts, hole: Int, normalized: String) -> ParseOutcome {
        var shot = ShotDraft(hole: hole)
        shot.club = facts.club
        shot.resultLie = facts.resultLie
        shot.startLie = facts.startLie
        shot.miss = facts.miss
        shot.penaltyStrokes = facts.penalty
        shot.requiresTapToCommit = facts.outOfBounds
        var warnings: [String] = []
        var confidence = 0.0
        var question: VoiceQuestion?
        var guess = false

        let club = facts.club ?? (facts.feet != nil ? .putter : .driver)
        let clubIsImplied = facts.club == nil
        shot.yardsToPinBefore = facts.yardsToPin
        shot.shotLengthYards = facts.shotLength

        if club.isPutter {
            shot.puttLengthFeet = facts.feet ?? facts.bareNumber.flatMap { (1...120).contains($0) ? $0 : nil }
            if facts.feet == nil, shot.puttLengthFeet != nil { guess = true }
        } else {
            shot.leaveFeet = facts.feet
            if let bare = facts.bareNumber, !clubIsImplied, shot.yardsToPinBefore == nil, shot.shotLengthYards == nil {
                // A driver number is how far it went. Woods and hybrids could mean either, so they ask; irons and wedges
                // are assumed to be yards to the pin and flagged as assumed.
                if club == .driver {
                    shot.shotLengthYards = bare
                } else if club.isDistanceClub {
                    shot.shotLengthYards = bare
                    guess = true
                    question = .distanceMeaning(bare)
                } else {
                    shot.yardsToPinBefore = bare
                    guess = true
                    if club.rawValue.hasPrefix("hybrid") { question = .distanceMeaning(bare) }
                }
            }
        }
        shot.distanceIsGuess = guess

        // Detail slots: any measured number or lie or miss.
        var details = 0
        if shot.yardsToPinBefore != nil { details += 1 }
        if shot.shotLengthYards != nil { details += 1 }
        if shot.puttLengthFeet != nil { details += 1 }
        if shot.leaveFeet != nil { details += 1 }
        if shot.resultLie != nil { details += 1 }
        if shot.miss != nil { details += 1 }
        if shot.startLie != nil { details += 1 }
        if facts.gir == .yes, shot.resultLie == nil { shot.resultLie = .green; details += 1 }
        if facts.penalty > 0, shot.resultLie == nil { details += 1 }

        if clubIsImplied {
            // No club named: a putt with feet reads as certain, anything else (a penalty, a lie) waits for a tap.
            confidence = details == 0 ? 0 : (facts.feet != nil ? 0.85 : 0.7)
        } else {
            confidence = details > 0 ? 0.85 : 0.5
        }
        if details > 1 { confidence += 0.05 * Double(min(details - 1, 2)) }
        if guess { confidence -= 0.15 }

        // Plausibility.
        let range = club.plausibleYards
        if !club.isPutter, !clubIsImplied {
            for yards in [shot.yardsToPinBefore, shot.shotLengthYards].compactMap({ $0 }) where !range.contains(yards) {
                confidence -= 0.3
                warnings.append("\(yards) yards is unusual for \(club.displayName.lowercased()).")
            }
            if let feet = shot.leaveFeet, feet > 150 { confidence -= 0.2; warnings.append("\(feet) feet looks off.") }
        } else if let feet = shot.puttLengthFeet, feet > 120 {
            confidence -= 0.3
        }
        // Contradiction: "hit the green" together with a miss.
        if shot.resultLie == .green, shot.miss != nil, facts.gir == .yes { confidence -= 0.3; warnings.append("Hit the green and missed it?") }

        confidence -= 0.05 * Double(min(facts.leftoverWords.count, 3))
        if !facts.leftoverWords.isEmpty { shot.note = String(facts.leftoverWords.joined(separator: " ").prefix(140)) }
        if let hit = facts.hittingNumber { shot.note = ((shot.note.map { $0 + " · " } ?? "") + "hitting \(hit)").prefix(140).description }
        // A question means the chip must wait for an answer.
        if question != nil { confidence = min(confidence, 0.75) }
        return ParseOutcome(command: .shot(shot), confidence: confidence, needsQuestion: nil, warnings: warnings, normalizedTranscript: normalized)
            .withQuestion(question)
    }

    // MARK: Hole result

    private static func holeOutcome(facts: Facts, hole: Int, context: VoiceContext, normalized: String) -> ParseOutcome {
        var draft = HoleDraft(hole: hole)
        draft.putts = facts.putts
        draft.greenInRegulation = facts.gir
        draft.missDirection = facts.miss
        draft.penaltyStrokes = facts.penalty
        var confidence = 0.0
        var question: VoiceQuestion?
        var warnings: [String] = []

        if let strokes = facts.explicitStrokes {
            draft.strokes = strokes
            confidence = 0.9
        } else if let relative = facts.relative {
            if let par = context.par {
                draft.strokes = par + relative
                draft.relativeToPar = relative
                confidence = 0.9
            } else {
                draft.relativeToPar = relative
                question = .needsPar(hole: hole)
                confidence = 0.6
            }
        } else if draft.putts != nil {
            confidence = 0.7
        } else {
            confidence = 0.6
        }
        if let strokes = draft.strokes, !ScoreRules.strokeRange.contains(strokes) {
            question = .checkStrokes(hole: hole)
            warnings.append("\(strokes) strokes is outside 1 to 15.")
            draft.strokes = nil
            confidence = 0.4
        }
        if let strokes = draft.strokes, let putts = draft.putts, putts >= strokes, strokes > 0 {
            warnings.append("\(putts) putts and \(strokes) strokes do not add up.")
            confidence -= 0.3
        }
        if let putts = draft.putts, !(0...6).contains(putts) { confidence -= 0.3; warnings.append("\(putts) putts looks off.") }
        if facts.gir != .unknown, draft.strokes != nil { confidence += 0.03 }
        if draft.putts != nil, draft.strokes != nil { confidence += 0.03 }
        confidence -= 0.05 * Double(min(facts.leftoverWords.count, 3))
        draft = draft.inferringGIR(par: context.par)
        return ParseOutcome(command: .holeResult(draft), confidence: confidence, needsQuestion: nil, warnings: warnings, normalizedTranscript: normalized)
            .withQuestion(question)
    }
}

extension ParseOutcome {
    fileprivate func withQuestion(_ question: VoiceQuestion?) -> ParseOutcome {
        var copy = self
        copy.needsQuestion = question
        return copy
    }
}
