import Foundation

/// Answers the four quick-ask questions from a report. Fully on-device and deterministic: plain rules over the
/// measured numbers, no model or network call.
public enum SwingCoachAdvisor {
    public static func answer(_ prompt: SwingCoachPrompt, report: SwingAnalysisReport) -> SwingCoachAnswer {
        switch prompt {
        case .overview: return overview(report)
        case .biggestFault: return biggestFault(report)
        case .drillCue: return drillCue(report)
        case .tourComparison: return tourComparison(report)
        }
    }

    /// "camera: Face on" or "camera: Face on, set by you". Empty for reports saved before the camera view existed.
    static func cameraLabel(_ report: SwingAnalysisReport) -> String {
        guard let view = report.cameraView else { return "" }
        return " (camera: \(view.title)\(report.cameraViewSource == .manual ? ", set by you" : ""))"
    }

    /// The shoulder turn in words, with the camera view it was read from.
    static func shoulderTurnLine(_ report: SwingAnalysisReport) -> String {
        guard let metric = report.metric(.shoulderTurnAtTop) else {
            return "Shoulder turn at top: not measured\(cameraLabel(report))."
        }
        let degrees = "\(Int(metric.value.rounded()))°"
        let value = metric.isLowerBound == true ? "about \(degrees) or more" : "about \(degrees)"
        return "Shoulder turn at top: \(value)\(cameraLabel(report))."
    }

    static func overview(_ report: SwingAnalysisReport) -> SwingCoachAnswer {
        var body: [String] = [shoulderTurnLine(report)]
        if let fault = report.biggestFault {
            body.append("The one thing to work on first: \(fault.title.lowercased()). \(fault.detail)")
            let others = report.findings.dropFirst().map { $0.title.lowercased() }
            if !others.isEmpty { body.append("Also worth a look: \(others.joined(separator: ", ")).") }
        } else {
            body.append("Nothing measured falls outside the target ranges. Keep grooving this one.")
        }
        let good = report.metrics.filter { $0.displayState == .inRange }.map { "\($0.kind.title.lowercased()) \($0.formattedValue)" }
        if !good.isEmpty { body.append("In range: \(good.joined(separator: "; ")).") }
        let unscored = report.metrics.filter { $0.displayState == .informational }
            .map { "\($0.kind.title.lowercased()) \($0.formattedValue) (\($0.informationalReason ?? "not judged"))" }
        if !unscored.isEmpty { body.append("Not scored: \(unscored.joined(separator: "; ")).") }
        body.append(contentsOf: report.notes)
        return SwingCoachAnswer(
            prompt: .overview,
            headline: "Swing score \(report.swingScore) of 100",
            body: body,
            focusPhase: report.biggestFault?.phase ?? .top,
            overlays: [.skeleton, .handPath]
        )
    }

    static func biggestFault(_ report: SwingAnalysisReport) -> SwingCoachAnswer {
        guard let fault = report.biggestFault else {
            return SwingCoachAnswer(
                prompt: .biggestFault, headline: "No major fault found",
                body: ["Every measured checkpoint is inside its target range. Look at Impact to see the pose you want to repeat."],
                focusPhase: .impact, overlays: [.skeleton, .addressLine]
            )
        }
        return SwingCoachAnswer(
            prompt: .biggestFault, headline: fault.title,
            body: [fault.detail, "It costs \(fault.severity) points of your swing score. See \(fault.phase.title)."],
            focusPhase: fault.phase, overlays: fault.overlays
        )
    }

    static func drillCue(_ report: SwingAnalysisReport) -> SwingCoachAnswer {
        let drill = report.drills.first ?? .drill(.tempoThreeToOne)
        var body = ["Cue: \(drill.cue)"]
        body.append(contentsOf: drill.steps.enumerated().map { "\($0.offset + 1). \($0.element)" })
        body.append("Do \(drill.reps).")
        if report.drills.isEmpty { body.insert("No fault to fix, so here is a drill to keep your rhythm.", at: 0) }
        return SwingCoachAnswer(
            prompt: .drillCue, headline: drill.title, body: body,
            focusPhase: drill.phase, overlays: drill.overlays
        )
    }

    static func tourComparison(_ report: SwingAnalysisReport) -> SwingCoachAnswer {
        var body = report.metrics.map { metric -> String in
            let verdict: String
            switch metric.displayState {
            case .informational: verdict = "not scored: \(metric.informationalReason ?? "not judged")"
            case .inRange: verdict = "in range"
            case .outOfRange: verdict = metric.status == .below ? "below" : "above"
            }
            return "\(metric.kind.title): \(metric.formattedValue) (\(metric.reference.label.lowercased()) \(metric.formattedReference), \(verdict))"
        }
        if body.isEmpty { body = ["Not enough of your body was tracked to compare with tour ranges."] }
        switch report.cameraView {
        case .downTheLine:
            body.append("Turn angles come from one camera. Down the line, a shoulder line square to the camera shows its full width, so a turn of 90° or more reads as about 90°.")
        case .faceOn:
            body.append("Turn angles come from one camera. Face on, the two shoulders never overlap exactly, so a full turn reads as about 90° or more and a bigger turn looks the same. Hip turn is not measured face on.")
        case nil:
            body.append("Turn angles come from one camera, so they are estimates.")
        }
        return SwingCoachAnswer(
            prompt: .tourComparison, headline: "You vs tour ranges", body: body,
            focusPhase: .top, overlays: [.skeleton, .turnAngles]
        )
    }
}

/// What the Swing Coach screen is showing. Value type so it survives fold and unfold untouched.
public struct SwingCoachSessionState: Codable, Equatable, Sendable {
    public var selectedPhase: SwingKeyframePhase
    public var activePrompt: SwingCoachPrompt?
    public var visibleOverlays: Set<SwingOverlayKind>

    public static let defaultOverlays: Set<SwingOverlayKind> = [.skeleton, .handPath, .swingPlane]

    public init(selectedPhase: SwingKeyframePhase = .address, activePrompt: SwingCoachPrompt? = nil,
                visibleOverlays: Set<SwingOverlayKind> = SwingCoachSessionState.defaultOverlays) {
        self.selectedPhase = selectedPhase
        self.activePrompt = activePrompt
        self.visibleOverlays = visibleOverlays
    }

    public mutating func select(_ phase: SwingKeyframePhase) {
        selectedPhase = phase
    }

    /// Asks a quick-ask question: jumps to the answer's keyframe and shows exactly the marks that explain it.
    /// Asking the active question again clears it and returns to the default marks.
    @discardableResult
    public mutating func ask(_ prompt: SwingCoachPrompt, report: SwingAnalysisReport) -> SwingCoachAnswer? {
        if activePrompt == prompt {
            activePrompt = nil
            visibleOverlays = Self.defaultOverlays
            return nil
        }
        let answer = SwingCoachAdvisor.answer(prompt, report: report)
        activePrompt = prompt
        selectedPhase = answer.focusPhase
        visibleOverlays = Set(answer.overlays)
        return answer
    }

    public mutating func toggle(_ overlay: SwingOverlayKind) {
        if visibleOverlays.contains(overlay) { visibleOverlays.remove(overlay) } else { visibleOverlays.insert(overlay) }
    }

    /// A new swing was loaded.
    public mutating func reset() {
        self = SwingCoachSessionState()
    }
}
