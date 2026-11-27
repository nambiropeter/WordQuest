import SwiftUI
import UIKit
import WidgetKit

/// Where a `wordquest://` link wants to go.
enum DeepLink: Equatable {
    case continueLast
    case play(GameMode, themeId: String?)
    case multiplayer

    init?(url: URL) {
        guard url.scheme == DeepLinkURL.scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "continue":
            self = .continueLast
        case "multiplayer":
            self = .multiplayer
        case "play":
            guard let mode = parts.first.flatMap(GameMode.init(rawValue:)) else { return nil }
            self = .play(mode, themeId: parts.count > 1 ? parts[1] : nil)
        default:
            return nil
        }
    }
}

/// Holds a link that arrived from outside the view tree (App Intents, Home
/// Screen Quick Actions) until RootView, which owns the navigation stack,
/// picks it up — including on a cold launch, before RootView exists.
@MainActor
final class DeepLinkCenter: ObservableObject {
    static let shared = DeepLinkCenter()
    @Published var pending: URL?

    func open(_ url: URL) { pending = url }
}

/// Keeps the "continue" surfaces in step with play: the widget snapshot, the
/// dynamic Home Screen Quick Action and (through the snapshot) Siri's
/// "Continue WordQuest".
@MainActor
enum ContinueTracker {
    private static let modeKey = "wq.continue.mode"
    private static let themeKey = "wq.continue.theme"

    /// Called when a level screen opens.
    static func played(mode: GameMode, theme: GameTheme) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
        UserDefaults.standard.set(theme.id, forKey: themeKey)
        refresh()
    }

    /// Rebuilds the snapshot from the last theme played and current progress.
    static func refresh() {
        let progress = ProgressStore.shared
        guard let modeRaw = UserDefaults.standard.string(forKey: modeKey),
              let mode = GameMode(rawValue: modeRaw),
              let themeId = UserDefaults.standard.string(forKey: themeKey) else {
            updateQuickActions(nil)
            return
        }
        let theme = ContentStore.shared.theme(id: themeId)
        let snapshot = ContinueSnapshot(
            mode: mode.rawValue, themeId: theme.id, themeName: theme.name, themeIcon: theme.icon,
            colorPrimary: theme.colorPrimary, colorSecondary: theme.colorSecondary,
            nextLevel: progress.furthestReachedLevel(for: mode, theme: theme),
            totalStars: progress.totalStars, levelsCompleted: progress.levelsCompleted)
        if snapshot != ContinueSnapshot.load() {
            snapshot.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
        updateQuickActions(snapshot)
    }

    /// The static actions (Word Search, Trivia, Local Multiplayer) live in
    /// Info.plist; this adds "Continue" on top once there is something to continue.
    private static func updateQuickActions(_ snapshot: ContinueSnapshot?) {
        guard let snapshot else {
            UIApplication.shared.shortcutItems = []
            return
        }
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(
                type: snapshot.url.absoluteString,
                localizedTitle: "Continue",
                localizedSubtitle: "\(snapshot.themeName) \(snapshot.modeName) · Level \(snapshot.nextLevel)",
                icon: UIApplicationShortcutIcon(systemImageName: "play.fill"),
                userInfo: nil)
        ]
    }
}

/// Home Screen Quick Actions (long-press the app icon). SwiftUI has no hook
/// for them, so a scene delegate forwards them to DeepLinkCenter.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActionSceneDelegate.handle(item) }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = QuickActionSceneDelegate.self
        return config
    }
}

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Self.handle(shortcutItem)
        completionHandler(true)
    }

    static func handle(_ item: UIApplicationShortcutItem) {
        guard let url = URL(string: item.type) else { return }
        Task { @MainActor in DeepLinkCenter.shared.open(url) }
    }
}
