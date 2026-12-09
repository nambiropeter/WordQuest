import Foundation

/// Party modes layered on top of the original local multiplayer protocol.
///
/// Classic trivia keeps using the original `MultiplayerMessage` cases, so
/// phones still on an older WordQuest can play Classic with updated ones. The
/// new modes travel inside one extra case, `{"type":"party","party":{...}}`:
/// older builds can't decode that type and simply drop it, and the host only
/// lets a party mode start when every human in the room said hello with
/// `v >= MultiplayerMessage.partyVersion`.
///
/// Mirrored by Android's `models/PartyModels.kt` — keep both in sync.
enum PartyMode: String, Codable, CaseIterable, Identifiable {
    case classic, duel, tug, battle, race
    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .duel: return "Duel"
        case .tug: return "Tug of War"
        case .battle: return "Word Battle"
        case .race: return "Word Race"
        }
    }

    /// Label for the room's mode picker, short enough for five segments.
    var pickerTitle: String {
        switch self {
        case .battle: return "Battle"
        case .race: return "Race"
        default: return title
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "Everyone answers the same questions. Up to 8 players."
        case .duel: return "1 vs 1 trivia: speed round, steal round, double-points final."
        case .tug: return "Two teams. Fast correct answers pull the rope to your side."
        case .battle: return "Two teams race to find words on one shared word search grid."
        case .race: return "Every player for themselves on one word search grid. First to find a word scores it."
        }
    }

    var icon: String {
        switch self {
        case .classic: return "list.number"
        case .duel: return "bolt.fill"
        case .tug: return "arrow.left.and.right"
        case .battle: return "square.grid.3x3.fill"
        case .race: return "flag.checkered"
        }
    }

    var isTeamMode: Bool { self == .tug || self == .battle }

    /// Modes played on the shared word search grid (Word Battle, Word Race).
    var isWordSearch: Bool { self == .battle || self == .race }

    /// Lowest `hello.v` a guest needs to play this mode. Word Race arrived in
    /// v3; a v2 build can't decode `"mode":"race"`, so it must update first.
    var minVersion: Int { self == .race ? 3 : 2 }
}

struct PartyPlayer: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var team: Int?
    var bot: Bool?

    var isBot: Bool { bot ?? false }
    var teamIndex: Int { team ?? 0 }
}

struct PartyStat: Codable, Hashable {
    var playerId: String
    var correct = 0
    var answered = 0
    var totalMs = 0
    var bestStreak = 0
    var steals = 0
    var words = 0
    var points = 0
}

/// One flat message; only the fields a given `type` uses are present.
struct PartyMsg: Codable {
    var type: String
    var players: [PartyPlayer]?
    var mode: PartyMode?
    var themeIds: [String]?
    var draft: Bool?
    var playerId: String?
    var team: Int?
    var round: Int?
    var roundKind: String?
    var chooserId: String?
    var themeId: String?
    var seconds: Int?
    var qid: Int?
    var index: Int?
    var count: Int?
    var text: String?
    var options: [String]?
    var multiplier: Int?
    var choice: Int?
    var elapsedMs: Int?
    var correct: Int?
    var picks: [String: Int]?
    var gained: [String: Int]?
    var scores: [String: Int]?
    var streaks: [String: Int]?
    var disabled: [Int]?
    var rope: Int?
    var grid: [String]?
    var words: [String]?
    var word: String?
    var cells: [Int]?
    var tag: String?
    var stats: [PartyStat]?
    var winnerId: String?
    var winnerTeam: Int?
    var reason: String?

    init(_ type: String) { self.type = type }

    static func make(_ type: String, _ fill: (inout PartyMsg) -> Void = { _ in }) -> PartyMsg {
        var m = PartyMsg(type)
        fill(&m)
        return m
    }
}

enum PartyRoundKind: String {
    case speed, steal, final, tug

    var title: String {
        switch self {
        case .speed: return "Speed Round"
        case .steal: return "Steal Round"
        case .final: return "Final Round"
        case .tug: return "Tug of War"
        }
    }

    var blurb: String {
        switch self {
        case .speed: return "Both answer. Faster correct answers score more."
        case .steal: return "Buzz in first to answer. Miss it and your rival can steal."
        case .final: return "Double points. Everything is on the line."
        case .tug: return "Every correct answer pulls the rope your way."
        }
    }
}

enum PartyTeams {
    static let colors = ["#118AB2", "#EF476F"]
    static let names = ["Blue Team", "Pink Team"]
}

/// Word Race: one colour per player (by seat), for their found words.
enum PartyRacers {
    static let colors = ["#118AB2", "#EF476F", "#06D6A0", "#FB8500", "#7209B7", "#E9C46A", "#2A9D8F", "#E76F51"]
}

/// Quick taunts (ids on the wire, text labels in the UI).
enum PartyReactions {
    static let all: [(id: String, label: String)] = [
        ("gg", "GG"), ("nice", "Nice!"), ("fast", "Too fast"),
        ("close", "So close"), ("whoa", "Whoa"), ("again", "Again!"),
    ]
    static func label(_ id: String) -> String { all.first { $0.id == id }?.label ?? id }
}

/// Word Battle grid: generated by the host, sent to guests as rows of letters.
enum PartyGrid {
    static let size = 10

    static func make(from pool: [String], count: Int = 12) -> (rows: [String], words: [String]) {
        let candidates = Array(Set(pool.map { $0.uppercased().filter(\.isLetter) }))
            .filter { (3...size).contains($0.count) }
            .shuffled()
        var grid = Array(repeating: Array(repeating: Character(" "), count: size), count: size)
        var placed: [String] = []
        let directions = GridDirection.allCases.map(\.delta)

        for word in candidates where placed.count < count {
            // One word inside another (CAT, BOBCAT) would make the short one
            // findable in two places, so each grid keeps only one of them.
            guard !placed.contains(where: { $0.contains(word) || word.contains($0) }) else { continue }
            let letters = Array(word)
            var done = false
            for _ in 0..<80 where !done {
                let (dr, dc) = directions.randomElement()!
                let r0 = Int.random(in: 0..<size), c0 = Int.random(in: 0..<size)
                let rEnd = r0 + dr * (letters.count - 1), cEnd = c0 + dc * (letters.count - 1)
                guard (0..<size).contains(rEnd), (0..<size).contains(cEnd) else { continue }
                let fits = letters.indices.allSatisfy { i in
                    let ch = grid[r0 + dr * i][c0 + dc * i]
                    return ch == " " || ch == letters[i]
                }
                guard fits else { continue }
                for i in letters.indices { grid[r0 + dr * i][c0 + dc * i] = letters[i] }
                placed.append(word)
                done = true
            }
        }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let rows = grid.map { row in String(row.map { $0 == " " ? alphabet.randomElement()! : $0 }) }
        return (rows, placed.sorted())
    }

    /// True when `cells` run in one straight line (row, column or diagonal),
    /// each step to the next neighbouring cell, all inside the grid. The host
    /// checks this so a claim can't pick letters from anywhere.
    static func isStraightLine(_ cells: [Int]) -> Bool {
        guard cells.count >= 2, cells.allSatisfy({ (0..<(size * size)).contains($0) }) else { return false }
        let dr = cells[1] / size - cells[0] / size, dc = cells[1] % size - cells[0] % size
        guard abs(dr) <= 1, abs(dc) <= 1, dr != 0 || dc != 0 else { return false }
        for i in 1..<cells.count {
            let r0 = cells[i - 1] / size, c0 = cells[i - 1] % size
            guard cells[i] / size == r0 + dr, cells[i] % size == c0 + dc else { return false }
        }
        return true
    }

    static func spell(_ cells: [Int], rows: [String]) -> String {
        let chars = rows.map(Array.init)
        return String(cells.compactMap { idx -> Character? in
            let r = idx / size, c = idx % size
            guard r < chars.count, c < chars[r].count else { return nil }
            return chars[r][c]
        })
    }

    static func locate(_ word: String, rows: [String]) -> [Int]? {
        let chars = rows.map(Array.init)
        let letters = Array(word)
        for r in 0..<size { for c in 0..<size {
            for (dr, dc) in GridDirection.allCases.map(\.delta) {
                var cells: [Int] = []
                for i in letters.indices {
                    let rr = r + dr * i, cc = c + dc * i
                    guard (0..<size).contains(rr), (0..<size).contains(cc),
                          rr < chars.count, cc < chars[rr].count, chars[rr][cc] == letters[i] else { break }
                    cells.append(rr * size + cc)
                }
                if cells.count == letters.count { return cells }
            }
        }}
        return nil
    }
}
