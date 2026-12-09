import Foundation

/// Authoritative engine for the party modes, run only on the host's phone.
/// Inputs arrive through `handle(_:from:)` (guests, the host's own UI and bots);
/// every output goes through `emit`, which the view model sends to the guests
/// *and* applies to its own state, so host and guests render the same stream.
/// Android's `PartyHost.kt` is a line-by-line port — keep the rules in sync.
final class PartyHost {
    struct Settings {
        var mode: PartyMode = .classic
        var themeIds: [String] = []   // empty = all themes (Mixed)
        var draft = true
    }

    private enum Phase { case lobby, picking, roundIntro, question, buzzOpen, buzzAnswer, stealOpen, reveal, roundEnd, battle, over }
    private struct RoundPlan { let kind: PartyRoundKind; let count: Int; let seconds: Int; let multiplier: Int }
    struct LiveQuestion { let text: String; let options: [String]; let correct: Int; let difficulty: TriviaDifficulty }

    private let duelRounds = [
        RoundPlan(kind: .speed, count: 4, seconds: 12, multiplier: 1),
        RoundPlan(kind: .steal, count: 4, seconds: 10, multiplier: 1),
        RoundPlan(kind: .final, count: 3, seconds: 15, multiplier: 2),
    ]
    static let tugGoal = 50
    static let tugMaxQuestions = 20
    static let battleSeconds = 150
    static let maxPlayers = MultiplayerService.maxPeers

    let hostId: String
    private(set) var players: [PartyPlayer]
    private(set) var settings = Settings()
    private let emit: (PartyMsg) -> Void

    private var phase: Phase = .lobby
    private var matchId = 0
    private var phaseToken = 0

    private var scores: [String: Int] = [:]
    private var streaks: [String: Int] = [:]
    private var stats: [String: PartyStat] = [:]
    private var usedQuestions = Set<String>()
    private var round = 0
    private var qid = 0
    private var qIndex = 0
    private var roundQuestions: [LiveQuestion] = []
    private var roundThemes: [String] = []
    private var current: LiveQuestion?
    private var questionStart = Date()
    private var answers: [String: (choice: Int, ms: Int)] = [:]
    private var buzzerId: String?
    private var stealerId: String?
    private var disabled: [Int] = []
    private var chooserId: String?
    private var pickOptions: [String] = []
    private var rope = 0
    private var tugAsked = 0
    private var gridRows: [String] = []
    private var gridWords: [String] = []
    private var claims: [String: String] = [:]

    init(hostId: String, hostName: String, emit: @escaping (PartyMsg) -> Void) {
        self.hostId = hostId
        players = [PartyPlayer(id: hostId, name: hostName, team: 0, bot: nil)]
        self.emit = emit
    }

    var isInLobby: Bool { phase == .lobby || phase == .over }
    var humans: [PartyPlayer] { players.filter { !$0.isBot } }

    // MARK: - Lobby

    func broadcastRoom() {
        emit(.make("room") {
            $0.players = players
            $0.mode = settings.mode
            $0.themeIds = settings.themeIds
            $0.draft = settings.draft
        })
    }

    func update(_ change: (inout Settings) -> Void) {
        change(&settings)
        if settings.mode == .classic { players.removeAll(where: \.isBot) }
        if settings.mode == .duel {
            // Keep both humans if there are two; bots go first.
            while players.count > 2, let bot = players.lastIndex(where: \.isBot) { players.remove(at: bot) }
        }
        broadcastRoom()
    }

    func rename(_ id: String, to name: String) {
        guard let i = players.firstIndex(where: { $0.id == id }) else { return }
        players[i].name = name
        broadcastRoom()
    }

    /// Mirrors the room's human roster (the classic `players` list) into the
    /// party roster, keeping bots and existing team picks.
    func sync(humans: [PlayerInfo]) {
        guard isInLobby else { return }
        let ids = Set(humans.map(\.id))
        players.removeAll { !$0.isBot && !ids.contains($0.id) && $0.id != hostId }
        for h in humans {
            if let i = players.firstIndex(where: { $0.id == h.id }) {
                players[i].name = h.name
            } else {
                // A friend joining takes a bot's seat when the room is full for this mode.
                let limit = settings.mode == .duel ? 2 : Self.maxPlayers
                if players.count >= limit, let bot = players.lastIndex(where: \.isBot) { players.remove(at: bot) }
                players.append(PartyPlayer(id: h.id, name: h.name, team: smallerTeam(), bot: nil))
            }
        }
        broadcastRoom()
    }

    func join(id: String, name: String) {
        if let i = players.firstIndex(where: { $0.id == id }) {
            players[i].name = name
        } else {
            if players.count >= Self.maxPlayers, let bot = players.lastIndex(where: \.isBot) { players.remove(at: bot) }
            players.append(PartyPlayer(id: id, name: name, team: smallerTeam(), bot: nil))
        }
        broadcastRoom()
    }

    func remove(_ playerId: String) {
        guard players.contains(where: { $0.id == playerId }) else { return }
        players.removeAll { $0.id == playerId }
        if phase == .lobby || phase == .over { return broadcastRoom() }
        emit(.make("playerLeft") { $0.playerId = playerId })
        let over: Bool
        switch settings.mode {
        case .duel: over = true
        case .race: over = players.count < 2
        default: over = !(0...1).allSatisfy { t in players.contains { $0.teamIndex == t } }
        }
        if over { finish(reason: "left") }
    }

    func addBot() {
        guard isInLobby, settings.mode != .classic else { return }
        let limit = settings.mode == .duel ? 2 : Self.maxPlayers
        guard players.count < limit else { return }
        let names = ["Quizbot", "Brainy", "Sparky", "Professor", "Turbo", "Echo", "Nova"]
        let n = players.filter(\.isBot).count
        players.append(PartyPlayer(id: "bot-\(UUID().uuidString.prefix(6))", name: names[n % names.count],
                                   team: smallerTeam(), bot: true))
        broadcastRoom()
    }

    func removeBot(_ id: String) {
        guard isInLobby else { return }
        players.removeAll { $0.id == id && $0.isBot }
        broadcastRoom()
    }

    func setTeam(_ playerId: String, _ team: Int) {
        guard isInLobby, let i = players.firstIndex(where: { $0.id == playerId }) else { return }
        players[i].team = team == 1 ? 1 : 0
        broadcastRoom()
    }

    private func smallerTeam() -> Int {
        let zero = players.filter { $0.teamIndex == 0 }.count
        let one = players.filter { $0.teamIndex == 1 }.count
        return one < zero ? 1 : 0
    }

    /// Why the host can't start yet, or nil. `outdated` = humans whose app is too old for party modes.
    func startProblem(outdated: [String]) -> String? {
        if settings.mode != .classic, !outdated.isEmpty {
            return "\(outdated.joined(separator: ", ")) needs to update WordQuest to play \(settings.mode.title). Classic works for everyone."
        }
        switch settings.mode {
        case .classic: return nil
        case .duel: return players.count == 2 ? nil : "A duel needs exactly 2 players. Wait for a friend or add a bot."
        case .tug, .battle:
            let ok = (0...1).allSatisfy { t in players.contains { $0.teamIndex == t } }
            return ok ? nil : "Each team needs at least one player."
        case .race:
            return players.count >= 2 ? nil : "A race needs at least 2 players. Wait for friends or add a bot."
        }
    }

    // MARK: - Match flow

    func start() {
        guard settings.mode != .classic, isInLobby else { return }
        matchId += 1
        scores = Dictionary(uniqueKeysWithValues: players.map { ($0.id, 0) })
        streaks = scores
        stats = Dictionary(uniqueKeysWithValues: players.map { ($0.id, PartyStat(playerId: $0.id)) })
        round = 0; qid = 0; rope = 0; tugAsked = 0; claims = [:]
        broadcastRoom()
        switch settings.mode {
        case .duel: if settings.draft { beginPick() } else { startRound(themeId: "mixed") }
        case .tug: startRound(themeId: "mixed")
        case .battle, .race: startBattle()
        case .classic: break
        }
    }

    func stop() {
        matchId += 1
        phase = .lobby
    }

    private var selectedThemes: [String] {
        settings.themeIds.isEmpty ? ContentStore.shared.themes.map(\.id) : settings.themeIds
    }

    private func beginPick() {
        phase = .picking
        let ids = players.map(\.id)
        switch round {
        case 0: chooserId = ids.count > 1 ? ids[1] : ids[0]
        case 1: chooserId = ids[0]
        default:
            let sorted = ids.sorted { (scores[$0] ?? 0) < (scores[$1] ?? 0) }
            chooserId = (scores[sorted[0]] ?? 0) == (scores[sorted.last!] ?? 0) ? ids.last : sorted[0]
        }
        var options = Array(selectedThemes.shuffled().prefix(3))
        if selectedThemes.count > 1 { options.append("mixed") }
        pickOptions = options
        let seconds = 10
        emit(.make("pickStart") {
            $0.round = round
            $0.roundKind = duelRounds[round].kind.rawValue
            $0.chooserId = chooserId
            $0.themeIds = options
            $0.seconds = seconds
        })
        let token = nextToken()
        after(Double(seconds) + 0.5) { [weak self] in
            guard let self, self.phaseToken == token, self.phase == .picking else { return }
            self.startRound(themeId: options.randomElement() ?? "mixed")
        }
        if let chooser = player(chooserId), chooser.isBot {
            after(Double.random(in: 1.5...3)) { [weak self] in
                guard let self, self.phaseToken == token else { return }
                self.handle(.make("pick") { $0.themeId = options.randomElement() }, from: chooser.id)
            }
        }
    }

    private var plan: RoundPlan {
        settings.mode == .tug
            ? RoundPlan(kind: .tug, count: Self.tugMaxQuestions, seconds: 10, multiplier: 1)
            : duelRounds[min(round, duelRounds.count - 1)]
    }

    private func drawQuestions(count: Int, difficulties: Set<TriviaDifficulty>) -> [LiveQuestion] {
        var candidates = roundThemes.flatMap { ContentStore.shared.questions(for: $0) }
            .filter { !usedQuestions.contains($0.q) && $0.options.count >= 2 }
        let preferred = candidates.filter { difficulties.contains($0.difficulty) }
        if preferred.count >= count { candidates = preferred }
        return candidates.shuffled().prefix(count).map { data in
            usedQuestions.insert(data.q)
            let order = Array(data.options.indices).shuffled()
            return LiveQuestion(text: data.q, options: order.map { data.options[$0] },
                                correct: order.firstIndex(of: data.answer) ?? 0, difficulty: data.difficulty)
        }
    }

    private func startRound(themeId: String) {
        phase = .roundIntro
        let plan = plan
        roundThemes = themeId == "mixed" ? selectedThemes : [themeId]
        let difficulties: Set<TriviaDifficulty> = switch plan.kind {
        case .speed, .tug: [.easy, .medium]
        case .steal: [.medium]
        case .final: [.medium, .hard]
        }
        roundQuestions = drawQuestions(count: plan.count, difficulties: difficulties)
        qIndex = 0
        emit(.make("roundStart") {
            $0.round = round
            $0.roundKind = plan.kind.rawValue
            $0.themeId = themeId
            $0.count = roundQuestions.count
            $0.multiplier = plan.multiplier
        })
        let token = nextToken()
        after(3.0) { [weak self] in
            guard let self, self.phaseToken == token else { return }
            self.nextQuestion()
        }
    }

    private func nextQuestion() {
        guard qIndex < roundQuestions.count else { return endRound() }
        let q = roundQuestions[qIndex]
        current = q
        qid += 1
        answers = [:]
        buzzerId = nil; stealerId = nil; disabled = []
        questionStart = Date()
        let plan = plan
        phase = plan.kind == .steal ? .buzzOpen : .question
        let themeId = roundThemes.count == 1 ? roundThemes[0] : "mixed"
        emit(.make("question") {
            $0.qid = qid
            $0.round = round
            $0.roundKind = plan.kind.rawValue
            $0.index = qIndex
            $0.count = roundQuestions.count
            $0.text = q.text
            $0.options = q.options
            $0.seconds = plan.seconds
            $0.multiplier = plan.multiplier
            $0.themeId = themeId
        })
        let token = nextToken()
        after(Double(plan.seconds) + 0.6) { [weak self] in
            guard let self, self.phaseToken == token else { return }
            if self.phase == .question { self.resolveSimultaneous() }
            else if self.phase == .buzzOpen { self.reveal(gained: [:], picks: [:]) }
        }
        scheduleBots()
    }

    // MARK: - Inputs

    func handle(_ msg: PartyMsg, from playerId: String) {
        switch msg.type {
        case "pick":
            guard phase == .picking, playerId == chooserId, let id = msg.themeId, pickOptions.contains(id) else { return }
            startRound(themeId: id)
        case "answer":
            guard msg.qid == qid, let choice = msg.choice else { return }
            // Elapsed time comes from the host's own clock so a modified client
            // can't claim an instant answer.
            let ms = min(Int(Date().timeIntervalSince(questionStart) * 1000), plan.seconds * 1000)
            answer(playerId, choice: choice, ms: ms)
        case "buzz":
            guard msg.qid == qid, phase == .buzzOpen, player(playerId) != nil else { return }
            buzz(playerId)
        case "claim":
            guard phase == .battle, let word = msg.word, let cells = msg.cells else { return }
            claim(playerId, word: word, cells: cells)
        case "reaction":
            guard let tag = msg.tag, PartyReactions.all.contains(where: { $0.id == tag }) else { return }
            emit(.make("reaction") { $0.playerId = playerId; $0.tag = tag })
        case "setTeam":
            setTeam(playerId, msg.team ?? 0)
        default:
            break
        }
    }

    private func answer(_ playerId: String, choice: Int, ms: Int) {
        switch phase {
        case .question:
            guard answers[playerId] == nil, player(playerId) != nil else { return }
            answers[playerId] = (choice, max(0, ms))
            emit(.make("lockedIn") { $0.playerId = playerId; $0.qid = qid })
            if answers.count >= players.count {
                let token = nextToken()
                after(0.5) { [weak self] in
                    guard let self, self.phaseToken == token else { return }
                    self.resolveSimultaneous()
                }
            }
        case .buzzAnswer where playerId == buzzerId:
            resolveBuzz(choice: choice, ms: ms)
        case .stealOpen where playerId == stealerId:
            resolveSteal(choice: choice, ms: ms)
        default:
            break
        }
    }

    private func buzz(_ playerId: String) {
        phase = .buzzAnswer
        buzzerId = playerId
        questionStart = Date()
        emit(.make("buzzed") { $0.playerId = playerId; $0.qid = qid; $0.seconds = 6 })
        let token = nextToken()
        after(6.6) { [weak self] in
            guard let self, self.phaseToken == token, self.phase == .buzzAnswer else { return }
            self.resolveBuzz(choice: -1, ms: 6000)
        }
        if let bot = player(playerId), bot.isBot {
            after(Double.random(in: 1.2...2.6)) { [weak self] in
                guard let self, self.phaseToken == token, let q = self.current else { return }
                self.answer(bot.id, choice: self.botChoice(q, skill: 0.62), ms: 1800)
            }
        }
    }

    // MARK: - Scoring

    private func noteStreak(_ id: String) {
        let streak = streaks[id] ?? 0
        if streak > (stats[id]?.bestStreak ?? 0) { stats[id]?.bestStreak = streak }
    }

    private func resolveSimultaneous() {
        guard let q = current, phase == .question else { return }
        phase = .reveal
        let plan = plan
        let limit = Double(plan.seconds * 1000)
        var gained: [String: Int] = [:]
        var picks: [String: Int] = [:]
        let firstCorrect = answers.filter { $0.value.choice == q.correct }.min { $0.value.ms < $1.value.ms }?.key
        var pulls: [Int: [Int]] = [0: [], 1: []]

        for p in players {
            guard let a = answers[p.id] else {
                streaks[p.id] = 0
                pulls[p.teamIndex, default: []].append(0)
                continue
            }
            picks[p.id] = a.choice
            stats[p.id]?.answered += 1
            let speed = max(0, 1 - Double(a.ms) / limit)
            if a.choice == q.correct {
                streaks[p.id, default: 0] += 1
                stats[p.id]?.correct += 1
                stats[p.id]?.totalMs += a.ms
                noteStreak(p.id)
                if plan.kind == .tug {
                    let pull = 5 + Int((5 * speed).rounded())
                    pulls[p.teamIndex, default: []].append(pull)
                    gained[p.id] = pull * 10
                } else {
                    var points = 100 + Int((100 * speed).rounded())
                    if p.id == firstCorrect && answers.count > 1 { points += 25 }
                    if (streaks[p.id] ?? 0) >= 3 { points += 25 }
                    gained[p.id] = points * plan.multiplier
                }
            } else {
                streaks[p.id] = 0
                pulls[p.teamIndex, default: []].append(0)
            }
        }
        if plan.kind == .tug {
            tugAsked += 1
            func avg(_ xs: [Int]) -> Double { xs.isEmpty ? 0 : Double(xs.reduce(0, +)) / Double(xs.count) }
            rope += Int(((avg(pulls[1] ?? []) - avg(pulls[0] ?? [])) * 1.5).rounded())
            rope = min(max(rope, -Self.tugGoal), Self.tugGoal)
        }
        reveal(gained: gained, picks: picks)
    }

    private func resolveBuzz(choice: Int, ms: Int) {
        guard let q = current, let buzzer = buzzerId else { return }
        stats[buzzer]?.answered += 1
        if choice == q.correct {
            streaks[buzzer, default: 0] += 1
            stats[buzzer]?.correct += 1
            stats[buzzer]?.totalMs += ms
            noteStreak(buzzer)
            reveal(gained: [buzzer: 200], picks: [buzzer: choice])
            return
        }
        streaks[buzzer] = 0
        scores[buzzer, default: 0] -= 50
        guard let stealer = players.first(where: { $0.id != buzzer })?.id else {
            return reveal(gained: [buzzer: -50], picks: [buzzer: choice], alreadyApplied: [buzzer])
        }
        phase = .stealOpen
        stealerId = stealer
        disabled = choice >= 0 ? [choice] : []
        answers = [buzzer: (choice, ms)]
        questionStart = Date()
        emit(.make("stealOpen") {
            $0.playerId = stealer
            $0.qid = qid
            $0.disabled = disabled
            $0.seconds = 6
            $0.scores = scores
        })
        let token = nextToken()
        after(6.6) { [weak self] in
            guard let self, self.phaseToken == token, self.phase == .stealOpen else { return }
            self.resolveSteal(choice: -1, ms: 6000)
        }
        if let bot = player(stealer), bot.isBot {
            after(Double.random(in: 1.5...3)) { [weak self] in
                guard let self, self.phaseToken == token, let q = self.current else { return }
                var choice = self.botChoice(q, skill: 0.6)
                if self.disabled.contains(choice) { choice = q.correct }
                self.answer(bot.id, choice: choice, ms: 2000)
            }
        }
    }

    private func resolveSteal(choice: Int, ms: Int) {
        guard let q = current, let stealer = stealerId, let buzzer = buzzerId else { return }
        var picks = [buzzer: answers[buzzer]?.choice ?? -1]
        var gained = [buzzer: -50]
        if choice >= 0 {
            picks[stealer] = choice
            stats[stealer]?.answered += 1
        }
        if choice == q.correct {
            gained[stealer] = 150
            streaks[stealer, default: 0] += 1
            stats[stealer]?.correct += 1
            stats[stealer]?.steals += 1
            stats[stealer]?.totalMs += ms
            noteStreak(stealer)
        } else if choice >= 0 {
            streaks[stealer] = 0
        }
        reveal(gained: gained, picks: picks, alreadyApplied: [buzzer])
    }

    private func reveal(gained: [String: Int], picks: [String: Int], alreadyApplied: Set<String> = []) {
        guard let q = current else { return }
        phase = .reveal
        for (id, points) in gained where !alreadyApplied.contains(id) {
            scores[id, default: 0] += points
        }
        emit(.make("reveal") {
            $0.qid = qid
            $0.correct = q.correct
            $0.picks = picks
            $0.gained = gained
            $0.scores = scores
            $0.streaks = streaks
            if settings.mode == .tug { $0.rope = rope }
        })
        botReact(gained: gained)
        qIndex += 1
        let token = nextToken()
        after(3.0) { [weak self] in
            guard let self, self.phaseToken == token else { return }
            if self.settings.mode == .tug,
               abs(self.rope) >= Self.tugGoal || self.tugAsked >= Self.tugMaxQuestions || self.qIndex >= self.roundQuestions.count {
                self.finish()
            } else {
                self.nextQuestion()
            }
        }
    }

    private func endRound() {
        phase = .roundEnd
        emit(.make("roundEnd") { $0.round = round; $0.scores = scores })
        let token = nextToken()
        after(3.5) { [weak self] in
            guard let self, self.phaseToken == token else { return }
            self.round += 1
            if self.settings.mode == .duel && self.round < self.duelRounds.count {
                if self.settings.draft { self.beginPick() } else { self.startRound(themeId: "mixed") }
            } else {
                self.finish()
            }
        }
    }

    // MARK: - Word Battle / Word Race (same grid and claims; Race scores players, not teams)

    private func startBattle() {
        phase = .battle
        let pool = selectedThemes.flatMap { ContentStore.shared.words(for: $0) }
        let made = PartyGrid.make(from: pool, count: 12)
        gridRows = made.rows
        gridWords = made.words
        claims = [:]
        emit(.make("battleStart") {
            $0.grid = gridRows
            $0.words = gridWords
            $0.seconds = Self.battleSeconds
            $0.themeIds = settings.themeIds
        })
        let token = nextToken()
        after(Double(Self.battleSeconds) + 0.5) { [weak self] in
            guard let self, self.phaseToken == token, self.phase == .battle else { return }
            self.finish()
        }
        for bot in players where bot.isBot { scheduleBotClaim(bot, match: matchId) }
    }

    private func claim(_ playerId: String, word: String, cells: [Int]) {
        let upper = word.uppercased()
        guard gridWords.contains(upper), claims[upper] == nil, player(playerId) != nil,
              PartyGrid.isStraightLine(cells) else { return }
        let spelled = PartyGrid.spell(cells, rows: gridRows)
        guard spelled == upper || String(spelled.reversed()) == upper else { return }
        claims[upper] = playerId
        scores[playerId, default: 0] += upper.count * 10
        stats[playerId]?.words += 1
        emit(.make("claimed") {
            $0.playerId = playerId
            $0.word = upper
            $0.cells = cells
            $0.scores = scores
        })
        if claims.count == gridWords.count {
            let token = nextToken()
            after(1.2) { [weak self] in
                guard let self, self.phaseToken == token else { return }
                self.finish()
            }
        }
    }

    // MARK: - Finish

    private func finish(reason: String? = nil) {
        guard phase != .over else { return }
        phase = .over
        _ = nextToken()
        for id in scores.keys { stats[id]?.points = scores[id] ?? 0 }
        var msg = PartyMsg.make("matchEnd") {
            $0.scores = scores
            $0.stats = Array(stats.values)
            $0.reason = reason
        }
        switch settings.mode {
        case .duel:
            let ranked = players.sorted { (scores[$0.id] ?? 0) > (scores[$1.id] ?? 0) }
            if reason == "left" {
                msg.winnerId = players.first?.id ?? ""
            } else if ranked.count >= 2, scores[ranked[0].id] == scores[ranked[1].id] {
                msg.winnerId = ""
            } else {
                msg.winnerId = ranked.first?.id ?? ""
            }
        case .tug:
            msg.rope = rope
            msg.winnerTeam = reason == "left" ? remainingTeam() : rope < 0 ? 0 : rope > 0 ? 1 : -1
        case .battle:
            let t0 = teamScore(0), t1 = teamScore(1)
            msg.winnerTeam = reason == "left" ? remainingTeam() : t0 > t1 ? 0 : t1 > t0 ? 1 : -1
        case .race:
            // Highest score wins; "" = a tie at the top.
            let ranked = players.sorted { (scores[$0.id] ?? 0) > (scores[$1.id] ?? 0) }
            if ranked.count >= 2, scores[ranked[0].id] ?? 0 == scores[ranked[1].id] ?? 0 {
                msg.winnerId = ""
            } else {
                msg.winnerId = ranked.first?.id ?? ""
            }
        case .classic:
            break
        }
        emit(msg)
    }

    private func remainingTeam() -> Int {
        let has0 = players.contains { $0.teamIndex == 0 }, has1 = players.contains { $0.teamIndex == 1 }
        return has0 && !has1 ? 0 : has1 && !has0 ? 1 : -1
    }

    private func teamScore(_ team: Int) -> Int {
        players.filter { $0.teamIndex == team }.reduce(0) { $0 + (scores[$1.id] ?? 0) }
    }

    // MARK: - Bots

    private func scheduleBots() {
        guard let q = current else { return }
        let currentQid = qid
        let plan = plan
        for bot in players where bot.isBot {
            if plan.kind == .steal {
                guard Double.random(in: 0...1) < 0.55 else { continue }
                after(Double.random(in: 2.5...7)) { [weak self] in
                    guard let self, self.qid == currentQid, self.phase == .buzzOpen else { return }
                    self.buzz(bot.id)
                }
            } else {
                let delay = Double.random(in: 2.2...(Double(plan.seconds) * 0.7))
                after(delay) { [weak self] in
                    guard let self, self.qid == currentQid, self.phase == .question else { return }
                    self.answer(bot.id, choice: self.botChoice(q, skill: self.skill(for: q)), ms: Int(delay * 1000))
                }
            }
        }
    }

    private func skill(for q: LiveQuestion) -> Double {
        switch q.difficulty {
        case .easy: return 0.8
        case .medium: return 0.65
        case .hard: return 0.5
        }
    }

    private func botChoice(_ q: LiveQuestion, skill: Double) -> Int {
        if Double.random(in: 0...1) < skill { return q.correct }
        return q.options.indices.filter { $0 != q.correct }.randomElement() ?? q.correct
    }

    private func scheduleBotClaim(_ bot: PartyPlayer, match: Int) {
        after(Double.random(in: 9...16)) { [weak self] in
            guard let self, self.matchId == match, self.phase == .battle else { return }
            if let word = self.gridWords.filter({ self.claims[$0] == nil }).randomElement(),
               let cells = PartyGrid.locate(word, rows: self.gridRows) {
                self.claim(bot.id, word: word, cells: cells)
            }
            self.scheduleBotClaim(bot, match: match)
        }
    }

    private func botReact(gained: [String: Int]) {
        for bot in players where bot.isBot && Double.random(in: 0...1) < 0.3 {
            let tag = (gained[bot.id] ?? 0) > 0 ? ["fast", "gg"].randomElement()! : ["close", "whoa", "nice"].randomElement()!
            after(Double.random(in: 0.4...1.2)) { [weak self] in
                self?.emit(.make("reaction") { $0.playerId = bot.id; $0.tag = tag })
            }
        }
    }

    #if DEBUG
    /// Ad/demo recording only: the correct option for the live question.
    var debugCorrectIndex: Int? { current?.correct }
    var debugUnclaimedWord: (word: String, cells: [Int])? {
        guard let w = gridWords.filter({ claims[$0] == nil }).randomElement(),
              let cells = PartyGrid.locate(w, rows: gridRows) else { return nil }
        return (w, cells)
    }
    #endif

    // MARK: - Helpers

    private func player(_ id: String?) -> PartyPlayer? { players.first { $0.id == id } }

    private func nextToken() -> Int {
        phaseToken += 1
        return phaseToken
    }

    private func after(_ seconds: Double, _ work: @escaping () -> Void) {
        let match = matchId
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.matchId == match else { return }
            work()
        }
    }
}
