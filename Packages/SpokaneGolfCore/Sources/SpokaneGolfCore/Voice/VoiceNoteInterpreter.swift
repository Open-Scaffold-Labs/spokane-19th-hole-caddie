import Foundation

/// What a spoken Play-hole voice note was understood to say: the shots and the hole result, parsed with the same
/// VoiceCaddieParser the Voice Caddie uses. A note with several clauses ("driver in the fairway, 7 iron on the
/// green, two putts, par") is split on its commas and each clause is parsed on its own, because the parser reads
/// one command per phrase. When no clause is a shot or a hole result, the note stays a plain note.
public struct VoiceNoteInterpretation: Equatable, Sendable {
    public let transcript: String
    public let shots: [ShotDraft]
    public let holeResult: HoleDraft?

    public init(transcript: String, shots: [ShotDraft], holeResult: HoleDraft?) {
        self.transcript = transcript
        self.shots = shots
        self.holeResult = holeResult
    }

    /// True when something can be saved as stats. Otherwise the note is saved as plain text.
    public var hasStats: Bool { !shots.isEmpty || holeResult != nil }

    /// Lines shown to the golfer before saving, using each draft's existing summary.
    public var summaryLines: [String] {
        var lines = shots.map { $0.summary.isEmpty ? "Shot" : $0.summary }
        if let holeResult { lines.append(holeResult.summary) }
        return lines
    }
}

public enum VoiceNoteInterpreter {
    public static func interpret(_ transcript: String, context: VoiceContext, parser: VoiceCaddieParser = VoiceCaddieParser()) -> VoiceNoteInterpretation {
        let clauses = split(transcript)
        var shots: [ShotDraft] = []
        var hole: HoleDraft?

        func take(_ command: ParsedVoiceCommand) -> Bool {
            switch command {
            case var .shot(shot):
                shot.hole = context.currentHole
                shots.append(shot)
                return true
            case var .holeResult(result):
                result.hole = context.currentHole
                if var existing = hole {
                    if let s = result.strokes { existing.strokes = s }
                    if let r = result.relativeToPar { existing.relativeToPar = r }
                    if let p = result.putts { existing.putts = p }
                    if result.greenInRegulation != .unknown { existing.greenInRegulation = result.greenInRegulation }
                    if let m = result.missDirection { existing.missDirection = m }
                    existing.penaltyStrokes = max(existing.penaltyStrokes, result.penaltyStrokes)
                    hole = existing
                } else {
                    hole = result
                }
                return true
            default:
                return false
            }
        }

        let whole = parser.parse(transcript, context: context)
        if clauses.count <= 1 {
            _ = take(whole.command)
        } else {
            for clause in clauses {
                _ = take(parser.parse(clause, context: context).command)
            }
            // Nothing split cleanly: fall back to whatever the whole phrase says.
            if shots.isEmpty && hole == nil { _ = take(whole.command) }
        }
        return VoiceNoteInterpretation(transcript: transcript, shots: shots,
                                       holeResult: hole?.inferringGIR(par: context.par))
    }

    static func split(_ transcript: String) -> [String] {
        transcript
            .replacingOccurrences(of: " then ", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .replacingOccurrences(of: ".", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
