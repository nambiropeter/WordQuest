import Foundation

/// Deals a theme's words out to its levels like a deck of cards, so word
/// search levels don't keep serving the same words.
///
/// The whole pool is shuffled once (seeded per theme), and levels draw from
/// the front of that deck in order. A word only comes back after every other
/// word that fits the grid has been used, and then only from a fresh shuffle
/// of the used pile. On top of that:
/// - a level never repeats a word from the level just before it, even across
///   a reshuffle;
/// - a level never holds two words where one sits inside the other
///   (CAT with BOBCAT, BEE with BEETLE), since finding one would spell part
///   of the other.
///
/// Levels are dealt in order from level 1, so the result for a level is the
/// same on every launch and every device (Android ports this in WordDeck.kt).
enum WordDeck {
    static func words(
        pool rawPool: [String],
        seed: Int,
        level: Int,
        gridSize: (Int) -> Int,
        wordCount: (Int) -> Int
    ) -> [String] {
        var seen = Set<String>()
        let pool = rawPool.filter { seen.insert($0).inserted }
        guard !pool.isEmpty, level >= 1 else { return [] }

        var rng = SeededGenerator(seed: seed)
        var deck = pool.shuffled(using: &rng)
        var previous: [String] = []
        var current: [String] = []

        for l in 1...level {
            let size = gridSize(l)
            let count = wordCount(l)
            current = []
            var index = 0
            var reshuffled = false

            while current.count < count {
                if index >= deck.count {
                    // Deck ran dry for this grid: reshuffle the used pile onto
                    // the back. Words still in the deck (too long so far) stay
                    // ahead of the reused ones.
                    guard !reshuffled else { break }
                    reshuffled = true
                    let inDeck = Set(deck)
                    let used = pool.filter { !inDeck.contains($0) && !current.contains($0) }
                    if used.isEmpty { break }
                    deck += used.shuffled(using: &rng)
                    continue
                }
                let word = deck[index]
                let fits = word.count <= size
                    && !previous.contains(word)
                    && !current.contains { $0.contains(word) || word.contains($0) }
                if fits {
                    current.append(word)
                    deck.remove(at: index)
                } else {
                    index += 1
                }
            }
            previous = current
        }
        return current
    }
}
