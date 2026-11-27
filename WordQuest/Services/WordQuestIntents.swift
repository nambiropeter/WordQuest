import AppIntents
import Foundation

/// Siri, Spotlight, the Shortcuts app and the Action Button. Each intent opens
/// WordQuest and hands RootView a `wordquest://` link, the same path the
/// widgets and Quick Actions use.

enum ThemeOption: String, AppEnum {
    case animals, geography, movies, science, sports, food, history, music

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Theme"
    static var caseDisplayRepresentations: [ThemeOption: DisplayRepresentation] = [
        .animals: DisplayRepresentation(title: "Animals", image: .init(systemName: "pawprint.fill")),
        .geography: DisplayRepresentation(title: "Geography", image: .init(systemName: "globe.americas.fill")),
        .movies: DisplayRepresentation(title: "Movies & TV", image: .init(systemName: "film.fill")),
        .science: DisplayRepresentation(title: "Science", image: .init(systemName: "atom")),
        .sports: DisplayRepresentation(title: "Sports", image: .init(systemName: "sportscourt.fill")),
        .food: DisplayRepresentation(title: "Food & Cooking", image: .init(systemName: "fork.knife")),
        .history: DisplayRepresentation(title: "History", image: .init(systemName: "building.columns.fill")),
        .music: DisplayRepresentation(title: "Music", image: .init(systemName: "music.note")),
    ]
}

struct ContinueGameIntent: AppIntent {
    static var title: LocalizedStringResource = "Continue WordQuest"
    static var description = IntentDescription("Pick up the level you were on.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(DeepLinkURL.continueLast)
        return .result()
    }
}

struct PlayWordSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Word Search"
    static var description = IntentDescription("Open a word search level, in a theme of your choice.")
    static var openAppWhenRun = true

    @Parameter(title: "Theme")
    var theme: ThemeOption?

    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$theme) word search") }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(DeepLinkURL.play(mode: GameMode.wordSearch.rawValue, themeId: theme?.rawValue))
        return .result()
    }
}

struct PlayTriviaIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Trivia"
    static var description = IntentDescription("Open a trivia level, in a theme of your choice.")
    static var openAppWhenRun = true

    @Parameter(title: "Theme")
    var theme: ThemeOption?

    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$theme) trivia") }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(DeepLinkURL.play(mode: GameMode.trivia.rawValue, themeId: theme?.rawValue))
        return .result()
    }
}

struct LocalMultiplayerIntent: AppIntent {
    static var title: LocalizedStringResource = "Play with Friends"
    static var description = IntentDescription("Open Local Multiplayer to host or join a game nearby.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(DeepLinkURL.multiplayer)
        return .result()
    }
}

struct WordQuestShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueGameIntent(),
            phrases: ["Continue \(.applicationName)", "Resume \(.applicationName)", "Keep playing \(.applicationName)"],
            shortTitle: "Continue",
            systemImageName: "play.fill")
        AppShortcut(
            intent: PlayWordSearchIntent(),
            phrases: ["Play word search in \(.applicationName)",
                      "Play \(\.$theme) word search in \(.applicationName)",
                      "Start a \(.applicationName) word search"],
            shortTitle: "Word Search",
            systemImageName: "square.grid.3x3.fill")
        AppShortcut(
            intent: PlayTriviaIntent(),
            phrases: ["Play trivia in \(.applicationName)",
                      "Play \(\.$theme) trivia in \(.applicationName)",
                      "Start \(.applicationName) trivia"],
            shortTitle: "Trivia",
            systemImageName: "questionmark.circle.fill")
        AppShortcut(
            intent: LocalMultiplayerIntent(),
            phrases: ["Play \(.applicationName) with friends", "Start a \(.applicationName) party"],
            shortTitle: "Play with Friends",
            systemImageName: "person.2.fill")
    }
}
