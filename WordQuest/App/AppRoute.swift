import Foundation

enum AppRoute: Hashable {
    case themeSelect(GameMode)
    case levelMap(GameMode, GameTheme)
    case wordSearchGame(GameTheme, Int)
    case triviaGame(GameTheme, Int)
    case settings
    /// `wordSearch`: opened from a theme's With Others > Word Search, so hosting starts in Word Race.
    case multiplayer(GameTheme?, wordSearch: Bool = false)
}
