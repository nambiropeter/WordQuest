import ActivityKit
import Foundation

/// Starts, updates, and ends the Dynamic Island / Lock Screen Live Activity
/// for a solo trivia round. Every entry point is a safe no-op when Live
/// Activities aren't available (disabled in Settings, or an older iOS) or
/// when there's no active activity to act on.
@MainActor
final class TriviaActivityManager {
    static let shared = TriviaActivityManager()

    private var activity: Activity<TriviaActivityAttributes>?

    /// The round that started `activity`. When one round replaces another, the old
    /// screen disappears after the new one starts; this stops it ending the new one.
    private var owner: ObjectIdentifier?

    func hasActivity(ownedBy round: AnyObject) -> Bool {
        activity != nil && owner == ObjectIdentifier(round)
    }

    /// Ends activities from an earlier launch: if the app was killed mid-round
    /// nothing else ever takes them off the Dynamic Island.
    func endLeftovers() {
        for old in Activity<TriviaActivityAttributes>.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Force-quit: the app has a moment to run, so wait briefly for the end to go through.
    nonisolated func endAllBeforeExit() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for old in Activity<TriviaActivityAttributes>.activities {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private var isAvailable: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(owner round: AnyObject, theme: GameTheme, level: Int, totalQuestions: Int, timePerQuestion: Int, questionDeadline: Date) {
        guard isAvailable else { return }
        endActivity()
        owner = ObjectIdentifier(round)
        let attributes = TriviaActivityAttributes(
            themeName: theme.name,
            themeIcon: theme.icon,
            themeColorPrimaryHex: theme.colorPrimary,
            themeColorSecondaryHex: theme.colorSecondary,
            level: level
        )
        let state = TriviaActivityAttributes.ContentState(
            questionIndex: 0,
            totalQuestions: totalQuestions,
            score: 0,
            streak: 0,
            questionDeadline: questionDeadline,
            timePerQuestion: timePerQuestion,
            isAnswered: false,
            lastAnswerCorrect: nil
        )
        do {
            activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
        } catch {
            print("Live Activity failed to start: \(error.localizedDescription)")
        }
    }

    /// Called once per question boundary and once per answer — never on a
    /// per-second tick, since the countdown itself is system-rendered.
    func update(
        questionIndex: Int,
        totalQuestions: Int,
        score: Int,
        streak: Int,
        questionDeadline: Date,
        timePerQuestion: Int,
        isAnswered: Bool,
        lastAnswerCorrect: Bool?
    ) {
        guard let activity else { return }
        let state = TriviaActivityAttributes.ContentState(
            questionIndex: questionIndex,
            totalQuestions: totalQuestions,
            score: score,
            streak: streak,
            questionDeadline: questionDeadline,
            timePerQuestion: timePerQuestion,
            isAnswered: isAnswered,
            lastAnswerCorrect: lastAnswerCorrect
        )
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    func end(finalScore: Int) {
        guard let activity else { return }
        var final = activity.content.state
        final.score = finalScore
        final.isAnswered = true
        Task { await activity.end(.init(state: final, staleDate: nil), dismissalPolicy: .after(.now + 4)) }
        self.activity = nil
    }

    func cancel(ownedBy round: AnyObject) {
        guard owner == ObjectIdentifier(round) else { return }
        endActivity()
    }

    private func endActivity() {
        guard let activity else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        self.activity = nil
    }
}
