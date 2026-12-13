import AppIntents
import Foundation
import SpokaneGolfCore

struct StartSpokaneRoundIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a round"
    static let description = IntentDescription("Opens the app and starts a round.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        IntentBridge.enqueue(.startRound)
        return .result(dialog: "Starting your round.")
    }
}

struct LogShotIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a shot"
    static let description = IntentDescription("Logs a shot or a hole score from what you say, without opening the app.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "What you hit", requestValueDialog: "What did you hit?")
    var phrase: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = VoiceCaddieParser().parse(phrase, context: VoiceContext(currentHole: IntentBridge.currentHole))
        guard IntentBridge.isLoggable(outcome),
              IntentBridge.appendToJournal(outcome.command, utterance: phrase, confidence: outcome.confidence) else {
            return .result(dialog: "Didn't catch that. Open the app to type it.")
        }
        let reply = VoiceCaddieReplyBuilder.loggedReply(for: outcome.command)
        return .result(dialog: IntentDialog(stringLiteral: reply.text))
    }
}

struct AskDistanceToPinIntent: AppIntent {
    static let title: LocalizedStringResource = "Distance to the pin"
    static let description = IntentDescription("Opens the app and checks your distance to the pin.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        IntentBridge.enqueue(.askDistance)
        return .result(dialog: "Checking your distance.")
    }
}

struct SpokaneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSpokaneRoundIntent(),
            phrases: [
                "Start a round in \(.applicationName)",
                "Start my round in \(.applicationName)"
            ],
            shortTitle: "Start a round",
            systemImageName: "figure.golf"
        )
        AppShortcut(
            intent: LogShotIntent(),
            phrases: [
                "Log a shot in \(.applicationName)",
                "Log my shot in \(.applicationName)"
            ],
            shortTitle: "Log a shot",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: AskDistanceToPinIntent(),
            phrases: [
                "How far to the pin in \(.applicationName)",
                "Distance to the pin in \(.applicationName)"
            ],
            shortTitle: "Distance to the pin",
            systemImageName: "mappin.and.ellipse"
        )
    }
}
