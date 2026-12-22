import SwiftUI

struct RootView: View {
    @StateObject private var router = Router()
    @ObservedObject private var deepLinks = DeepLinkCenter.shared
    @EnvironmentObject private var progress: ProgressStore

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeView()
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .themeSelect(let mode):
                        ThemeSelectView(mode: mode)
                    case .levelMap(let mode, let theme):
                        LevelMapView(mode: mode, theme: theme)
                    case .wordSearchGame(let theme, let level):
                        WordSearchView(theme: theme, level: level)
                            .id(router.session)
                            .onAppear { ContinueTracker.played(mode: .wordSearch, theme: theme) }
                    case .triviaGame(let theme, let level):
                        TriviaView(theme: theme, level: level)
                            .id(router.session)
                            .onAppear { ContinueTracker.played(mode: .trivia, theme: theme) }
                    case .settings:
                        SettingsView()
                    case .multiplayer(let theme, let wordSearch):
                        MultiplayerLobbyView(initialTheme: theme, wordSearch: wordSearch)
                    }
                }
        }
        .environmentObject(router)
        .tint(.purple)
        // Widgets, Quick Actions and Siri/Shortcuts all arrive as wordquest:// links.
        .onOpenURL { open($0) }
        .onReceive(deepLinks.$pending.compactMap { $0 }) { url in
            deepLinks.pending = nil
            open(url)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            TriviaActivityManager.shared.endAllBeforeExit()
        }
        .onChange(of: progress.levelsCompleted) { ContinueTracker.refresh() }
        .onChange(of: progress.totalStars) { ContinueTracker.refresh() }
        .task {
            TriviaActivityManager.shared.endLeftovers()
            ContinueTracker.refresh()
            #if DEBUG
            // Test hook: `-openURL wordquest://...` follows a link as if a widget,
            // Quick Action or Siri sent it (simctl openurl stops at a confirm dialog).
            if let raw = UserDefaults.standard.string(forKey: "openURL"), let url = URL(string: raw) {
                open(url)
                return
            }
            // App Store screenshots: `-screenshotRoute <route>` opens that screen
            // directly and keeps Game Center / ad consent sheets out of the shot.
            if UserDefaults.standard.string(forKey: "screenshotRoute") != nil {
                if let route = Self.screenshotRoute { router.push(route) }
                return
            }
            #endif
            GameCenterManager.shared.authenticate()
            AdsManager.shared.start()
        }
    }

    private func open(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        router.resetForLink()
        switch link {
        case .continueLast:
            if let s = ContinueSnapshot.load(), let mode = GameMode(rawValue: s.mode) {
                play(mode, theme: ContentStore.shared.theme(id: s.themeId))
            }
        case .play(let mode, let themeId):
            if let themeId, ContentStore.shared.themes.contains(where: { $0.id == themeId }) {
                play(mode, theme: ContentStore.shared.theme(id: themeId))
            } else {
                router.push(.themeSelect(mode))
            }
        case .multiplayer:
            router.push(.multiplayer(nil))
        }
    }

    /// Opens the next level of a theme, with its level map underneath so Back
    /// lands somewhere sensible.
    private func play(_ mode: GameMode, theme: GameTheme) {
        let level = progress.furthestReachedLevel(for: mode, theme: theme)
        router.push(.levelMap(mode, theme))
        router.push(mode == .wordSearch ? .wordSearchGame(theme, level) : .triviaGame(theme, level))
    }

    #if DEBUG
    /// "themes:wordSearch", "map:trivia:science", "word:animals:12", "trivia:history:4",
    /// "multiplayer", or "home" (anything unrecognised stays on the home screen).
    private static var screenshotRoute: AppRoute? {
        guard let arg = UserDefaults.standard.string(forKey: "screenshotRoute") else { return nil }
        let parts = arg.split(separator: ":").map(String.init)
        let store = ContentStore.shared
        switch parts.first {
        case "themes":
            return .themeSelect(GameMode(rawValue: parts[1]) ?? .wordSearch)
        case "map":
            return .levelMap(GameMode(rawValue: parts[1]) ?? .wordSearch, store.theme(id: parts[2]))
        case "word":
            return .wordSearchGame(store.theme(id: parts[1]), Int(parts[2]) ?? 1)
        case "trivia":
            return .triviaGame(store.theme(id: parts[1]), Int(parts[2]) ?? 1)
        case "multiplayer":
            return .multiplayer(nil)
        case "settings":
            return .settings
        default:
            return nil
        }
    }
    #endif
}
