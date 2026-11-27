import Foundation

/// "Where the player left off", shared between the app and its widgets
/// through the App Group's UserDefaults. The app writes it (ContinueTracker);
/// the Home/Lock Screen widgets only read it.
struct ContinueSnapshot: Codable, Equatable {
    static let appGroup = "group.com.mamatiquest.app"
    private static let key = "wq.continue.snapshot"

    var mode: String          // GameMode raw value: "wordSearch" | "trivia"
    var themeId: String
    var themeName: String
    var themeIcon: String
    var colorPrimary: String
    var colorSecondary: String
    var nextLevel: Int
    var totalStars: Int
    var levelsCompleted: Int

    var modeName: String { mode == "trivia" ? "Trivia" : "Word Search" }
    var modeIcon: String { mode == "trivia" ? "questionmark.circle.fill" : "square.grid.3x3.fill" }

    /// Deep link that resumes this exact theme and mode.
    var url: URL { DeepLinkURL.play(mode: mode, themeId: themeId) }

    static var store: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load() -> ContinueSnapshot? {
        guard let data = store?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ContinueSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.store?.set(data, forKey: Self.key)
    }
}

/// `wordquest://` links used by widgets, Quick Actions and App Shortcuts.
enum DeepLinkURL {
    static let scheme = "wordquest"
    static let continueLast = URL(string: "wordquest://continue")!
    static let multiplayer = URL(string: "wordquest://multiplayer")!

    static func play(mode: String, themeId: String? = nil) -> URL {
        URL(string: "wordquest://play/\(mode)" + (themeId.map { "/\($0)" } ?? ""))!
    }
}
