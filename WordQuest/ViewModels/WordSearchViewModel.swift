import SwiftUI
import Combine

@MainActor
final class WordSearchViewModel: ObservableObject {
    @Published private(set) var puzzle: WordSearchPuzzle
    @Published private(set) var currentSelection: [GridPosition] = []
    @Published private(set) var foundPaths: [[GridPosition]] = []
    /// Letters revealed so far for the word currently being hinted, in
    /// spelling order. Each hint extends it by one letter, tracing the word
    /// like a match line, and it stays on screen until that word is found.
    @Published private(set) var hintedPath: [GridPosition] = []
    @Published private(set) var hintsRemaining: Int
    @Published private(set) var hintsUsed = 0
    @Published private(set) var elapsedSeconds: Int = 0
    @Published private(set) var isComplete = false
    @Published var lastFoundWasCorrect: Bool?

    private var dragStart: GridPosition?
    private var hintedWordIndex: Int?
    private var timer: Timer?
    let level: Int
    let theme: GameTheme

    init(theme: GameTheme, level: Int) {
        self.theme = theme
        self.level = level
        let p = LevelCatalog.wordSearchLevel(theme: theme, level: level)
        self.puzzle = p
        self.hintsRemaining = p.hintsAllowed
    }

    var totalWords: Int { puzzle.placedWords.count }
    var foundCount: Int { puzzle.placedWords.filter { $0.isFound }.count }
    var progress: Double { totalWords == 0 ? 0 : Double(foundCount) / Double(totalWords) }

    func startTimer() {
        stopTimer()
        guard !isComplete else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedSeconds += 1
            }
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func beginSelection(at position: GridPosition) {
        dragStart = position
        currentSelection = [position]
    }

    func updateSelection(to position: GridPosition) {
        guard let start = dragStart else { return }
        currentSelection = Self.straightLine(from: start, to: position) ?? [start]
    }

    func endSelection() {
        defer {
            dragStart = nil
            currentSelection = []
        }
        guard currentSelection.count > 1 else { return }
        checkSelection(currentSelection)
    }

    /// Matches by spelling, not by where the word was placed: the filler letters
    /// can spell a listed word a second time, and that copy is just as right.
    private func checkSelection(_ selection: [GridPosition]) {
        let spelled = String(selection.map { puzzle.letters[$0.row][$0.col] })
        let backwards = String(spelled.reversed())
        for (index, placed) in puzzle.placedWords.enumerated() where !placed.isFound {
            if placed.word == spelled || placed.word == backwards {
                puzzle.placedWords[index].isFound = true
                foundPaths.append(selection)
                if index == hintedWordIndex {
                    hintedWordIndex = nil
                    hintedPath = []
                }
                lastFoundWasCorrect = true
                SoundManager.wordFound()
                Haptics.success()
                checkCompletion()
                return
            }
        }
        lastFoundWasCorrect = false
        Haptics.error()
    }

    /// Reveals the next letter of the word being hinted, starting a new
    /// unfound word when there isn't one in progress (or it's fully shown).
    func useHint() {
        guard hintsRemaining > 0 else { return }
        if let index = hintedWordIndex, hintedPath.count < puzzle.placedWords[index].path.count {
            hintedPath = Array(puzzle.placedWords[index].path.prefix(hintedPath.count + 1))
        } else if let index = puzzle.placedWords.indices.first(where: { !puzzle.placedWords[$0].isFound && $0 != hintedWordIndex }) {
            hintedWordIndex = index
            hintedPath = [puzzle.placedWords[index].path[0]]
        } else {
            return
        }
        hintsRemaining -= 1
        hintsUsed += 1
        Haptics.light()
    }

    /// Reward for watching an opt-in rewarded ad.
    func grantHint() {
        hintsRemaining += 1
    }

    private func checkCompletion() {
        guard foundCount == totalWords, totalWords > 0 else { return }
        isComplete = true
        stopTimer()
        SoundManager.levelComplete()
        HapticsPlayer.shared.playLevelComplete()

        let stars = computeStars()
        ProgressStore.shared.recordCompletion(
            level: level,
            mode: .wordSearch,
            theme: theme,
            stars: stars,
            score: foundCount * 100 + hintsRemaining * 20,
            timeSeconds: elapsedSeconds
        )
    }

    func computeStars() -> Int {
        let parTime = 20 + totalWords * 15
        if elapsedSeconds <= parTime && hintsUsed == 0 { return 3 }
        if elapsedSeconds <= parTime * 2 { return 2 }
        return 1
    }

    #if DEBUG
    /// Ad/demo capture only (`-demoAutoplay YES`): plays the level through the
    /// real selection code, dragging across each word letter by letter.
    func demoAutoplay() async {
        try? await Task.sleep(for: .seconds(1.4))
        useHint()
        try? await Task.sleep(for: .seconds(0.5))
        useHint()
        try? await Task.sleep(for: .seconds(0.7))
        for index in puzzle.placedWords.indices where !puzzle.placedWords[index].isFound {
            let path = puzzle.placedWords[index].path
            beginSelection(at: path[0])
            for position in path.dropFirst() {
                try? await Task.sleep(for: .seconds(0.075))
                updateSelection(to: position)
            }
            try? await Task.sleep(for: .seconds(0.18))
            endSelection()
            try? await Task.sleep(for: .seconds(0.55))
        }
    }
    #endif

    static func straightLine(from start: GridPosition, to end: GridPosition) -> [GridPosition]? {
        let dr = end.row - start.row
        let dc = end.col - start.col
        guard dr != 0 || dc != 0 else { return [start] }
        guard dr == 0 || dc == 0 || abs(dr) == abs(dc) else { return nil }

        let steps = max(abs(dr), abs(dc))
        let stepR = dr == 0 ? 0 : dr / abs(dr)
        let stepC = dc == 0 ? 0 : dc / abs(dc)

        return (0...steps).map { i in
            GridPosition(row: start.row + stepR * i, col: start.col + stepC * i)
        }
    }
}
