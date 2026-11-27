import SwiftUI

/// Client-side state for the party modes, built from the host's `PartyMsg`
/// stream (the host applies its own messages here too).
struct PartyState {
    enum Stage { case pick, roundIntro, question, reveal, roundEnd, battle }

    struct Question {
        var qid: Int
        var text: String
        var options: [String]
        var seconds: Int
        var multiplier: Int
        var kind: PartyRoundKind
        var index: Int
        var count: Int
        var themeId: String
        var startedAt = Date()
        var myChoice: Int?
        var locked: Set<String> = []
        var buzzerId: String?
        var buzzEnds: Date?
        var stealerId: String?
        var stealEnds: Date?
        var disabled: [Int] = []
    }

    struct Battle {
        var rows: [String]
        var words: [String]
        var endsAt: Date
        var claims: [String: (playerId: String, cells: [Int])] = [:]
    }

    struct Floating: Identifiable {
        let id = UUID()
        let playerId: String
        let text: String
    }

    var stage: Stage = .pick
    var pick: PartyMsg?
    var pickEnds = Date()
    var roundInfo: PartyMsg?
    var question: Question?
    var reveal: PartyMsg?
    var scores: [String: Int] = [:]
    var streaks: [String: Int] = [:]
    var rope = 0
    var battle: Battle?
    var result: PartyMsg?
    var floating: [Floating] = []
}

extension MultiplayerViewModel {
    static let mixedTheme = GameTheme(id: "mixed", name: "Mixed", icon: "sparkles", colorPrimary: "#7209B7", colorSecondary: "#EF476F")

    func theme(_ id: String?) -> GameTheme {
        guard let id, id != "mixed" else { return Self.mixedTheme }
        return ContentStore.shared.theme(id: id)
    }

    /// Theme shown for a Classic game: the one picked, or "Mixed" for several/all.
    var classicTheme: GameTheme {
        selectedThemeIDs.count == 1 ? theme(selectedThemeIDs[0]) : Self.mixedTheme
    }

    func partyPlayer(_ id: String?) -> PartyPlayer? { partyPlayers.first { $0.id == id } }
    var myTeam: Int { partyPlayer(myID)?.teamIndex ?? 0 }
    var duelOpponent: PartyPlayer? { partyPlayers.first { $0.id != myID } }
    /// Highlight colour for a player's words: their team's in Word Battle,
    /// their own (by seat) in Word Race.
    func claimColor(_ playerId: String?) -> Color {
        if mode == .race {
            let seat = partyPlayers.firstIndex { $0.id == playerId } ?? 0
            return Color(hex: PartyRacers.colors[seat % PartyRacers.colors.count])
        }
        return Color(hex: PartyTeams.colors[partyPlayer(playerId)?.teamIndex ?? 0])
    }

    func teamScore(_ team: Int) -> Int {
        partyPlayers.filter { $0.teamIndex == team }.reduce(0) { $0 + (party.scores[$1.id] ?? 0) }
    }

    // MARK: - Host controls

    var outdatedPlayers: [String] {
        players.filter { $0.id != myID && (versionOf($0.id) ?? 1) < mode.minVersion }.map(\.name)
    }

    var startProblem: String? {
        guard isHost else { return nil }
        if mode == .classic { return players.isEmpty ? "No players" : nil }
        return partyHostStartProblem(outdated: outdatedPlayers)
    }

    func setMode(_ newMode: PartyMode) {
        guard isHost else { return }
        updatePartySettings { $0.mode = newMode }
    }

    func setDraft(_ on: Bool) {
        guard isHost else { return }
        updatePartySettings { $0.draft = on }
    }

    func toggleTheme(_ id: String?) {
        var ids = selectedThemeIDs
        if let id {
            if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
            if ids.count == ContentStore.shared.themes.count { ids = [] }
        } else {
            ids = []
        }
        let order = ContentStore.shared.themes.map(\.id)
        let sorted = order.filter(ids.contains)
        setSelectedThemes(sorted)
        updatePartySettings { $0.themeIds = sorted }
    }

    func isThemeSelected(_ id: String?) -> Bool {
        guard let id else { return selectedThemeIDs.isEmpty }
        return selectedThemeIDs.contains(id)
    }

    // MARK: - Inputs

    func partyAnswer(_ choice: Int) {
        guard var q = party.question, party.stage == .question, q.myChoice == nil else { return }
        if q.kind == .steal {
            let mine = (q.buzzerId == myID && q.stealerId == nil) || q.stealerId == myID
            guard mine, !q.disabled.contains(choice) else { return }
        }
        q.myChoice = choice
        party.question = q
        Haptics.light()
        sendParty(.make("answer") { $0.qid = q.qid; $0.choice = choice })
    }

    func partyBuzz() {
        guard let q = party.question, party.stage == .question, q.kind == .steal, q.buzzerId == nil else { return }
        Haptics.light()
        sendParty(.make("buzz") { $0.qid = q.qid })
    }

    func partyPick(_ themeId: String) {
        guard party.stage == .pick, party.pick?.chooserId == myID else { return }
        sendParty(.make("pick") { $0.themeId = themeId })
    }

    func partyClaim(word: String, cells: [Int]) {
        sendParty(.make("claim") { $0.word = word; $0.cells = cells })
    }

    func partyReact(_ tag: String) {
        sendParty(.make("reaction") { $0.tag = tag })
    }

    func setMyTeam(_ team: Int) {
        if isHost { moveToTeam(myID, team) } else { sendParty(.make("setTeam") { $0.team = team }) }
    }

    // MARK: - Applying host messages

    func applyParty(_ msg: PartyMsg) {
        #if DEBUG
        defer { demoAutoplay(msg) }
        #endif
        switch msg.type {
        case "room":
            partyPlayers = msg.players ?? partyPlayers
            setPartySettings(mode: msg.mode ?? .classic, themeIds: msg.themeIds ?? [], draft: msg.draft ?? true)
            if !isHost && phase == .results && msg.reason == "lobby" { phase = .lobby }
        case "pickStart":
            beginPartyMatchIfNeeded(round: msg.round)
            party.pick = msg
            party.pickEnds = Date().addingTimeInterval(Double(msg.seconds ?? 10))
            party.stage = .pick
        case "roundStart":
            beginPartyMatchIfNeeded(round: msg.round)
            party.roundInfo = msg
            party.stage = .roundIntro
        case "question":
            beginPartyMatchIfNeeded(round: msg.round)
            party.question = PartyState.Question(
                qid: msg.qid ?? 0, text: msg.text ?? "", options: msg.options ?? [],
                seconds: msg.seconds ?? 10, multiplier: msg.multiplier ?? 1,
                kind: PartyRoundKind(rawValue: msg.roundKind ?? "") ?? .speed,
                index: msg.index ?? 0, count: msg.count ?? 0, themeId: msg.themeId ?? "mixed")
            party.reveal = nil
            party.stage = .question
        case "lockedIn":
            guard let id = msg.playerId, party.question?.qid == msg.qid else { return }
            party.question?.locked.insert(id)
        case "buzzed":
            guard party.question?.qid == msg.qid else { return }
            party.question?.buzzerId = msg.playerId
            party.question?.buzzEnds = Date().addingTimeInterval(Double(msg.seconds ?? 6))
        case "stealOpen":
            guard party.question?.qid == msg.qid else { return }
            party.question?.stealerId = msg.playerId
            party.question?.disabled = msg.disabled ?? []
            party.question?.stealEnds = Date().addingTimeInterval(Double(msg.seconds ?? 6))
            if msg.playerId == myID { party.question?.myChoice = nil }
            if let s = msg.scores { party.scores = s }
        case "reveal":
            guard party.question?.qid == msg.qid else { return }
            party.reveal = msg
            party.stage = .reveal
            party.scores = msg.scores ?? party.scores
            party.streaks = msg.streaks ?? party.streaks
            if let r = msg.rope { withAnimation(.spring(response: 0.6, dampingFraction: 0.6)) { party.rope = r } }
            if (msg.gained?[myID] ?? 0) > 0 { Haptics.success() }
            else if msg.picks?[myID] != nil { Haptics.error() }
        case "roundEnd":
            party.scores = msg.scores ?? party.scores
            party.stage = .roundEnd
        case "battleStart":
            beginPartyMatchIfNeeded(round: 0, force: true)
            party.battle = PartyState.Battle(rows: msg.grid ?? [], words: msg.words ?? [],
                                             endsAt: Date().addingTimeInterval(Double(msg.seconds ?? 150)))
            party.stage = .battle
        case "claimed":
            guard let word = msg.word, let id = msg.playerId else { return }
            party.battle?.claims[word] = (id, msg.cells ?? [])
            party.scores = msg.scores ?? party.scores
            if id == myID { Haptics.success() }
        case "matchEnd":
            party.scores = msg.scores ?? party.scores
            if let r = msg.rope { party.rope = r }
            party.result = msg
            finishPartyMatch(msg)
        case "reaction":
            guard let id = msg.playerId, let tag = msg.tag else { return }
            floatText(id, PartyReactions.label(tag))
        case "playerLeft":
            guard let id = msg.playerId else { return }
            if let p = partyPlayer(id) { floatText(id, "\(p.name) left") }
            partyPlayers.removeAll { $0.id == id }
        default:
            break
        }
    }

    private func beginPartyMatchIfNeeded(round: Int?, force: Bool = false) {
        guard phase != .playing || force else { return }
        let keepRoster = partyPlayers
        party = PartyState()
        party.scores = Dictionary(uniqueKeysWithValues: keepRoster.map { ($0.id, 0) })
        setPhasePlaying()
    }

    private func floatText(_ playerId: String, _ text: String) {
        let item = PartyState.Floating(playerId: playerId, text: text)
        party.floating.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            self?.party.floating.removeAll { $0.id == item.id }
        }
    }

    #if DEBUG
    /// `-partyDemo YES` (ad recordings only): the local host plays by itself —
    /// answers fast and mostly right, buzzes in, steals, picks themes and claims words.
    private func demoAutoplay(_ msg: PartyMsg) {
        guard UserDefaults.standard.bool(forKey: "partyDemo"), isHost, let host = debugHost else { return }
        let me = myID
        func later(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
        func smartChoice(_ q: PartyState.Question) -> Int {
            let correct = host.debugCorrectIndex ?? 0
            if Double.random(in: 0...1) < 0.88 { return correct }
            return q.options.indices.filter { $0 != correct && !q.disabled.contains($0) }.randomElement() ?? correct
        }
        switch msg.type {
        case "pickStart" where msg.chooserId == me:
            let pick = msg.themeIds?.first(where: { $0 != "mixed" }) ?? "mixed"
            later(1.8) { [weak self] in self?.partyPick(pick) }
        case "question":
            let qid = msg.qid
            if msg.roundKind == PartyRoundKind.steal.rawValue {
                later(1.6) { [weak self] in
                    guard let self, self.party.question?.qid == qid else { return }
                    self.partyBuzz()
                }
            } else {
                later(Double.random(in: 1.6...3.0)) { [weak self] in
                    guard let self, let q = self.party.question, q.qid == qid else { return }
                    self.partyAnswer(smartChoice(q))
                }
            }
        case "buzzed" where msg.playerId == me, "stealOpen" where msg.playerId == me:
            let qid = msg.qid
            later(1.4) { [weak self] in
                guard let self, let q = self.party.question, q.qid == qid else { return }
                self.partyAnswer(smartChoice(q))
            }
        case "battleStart":
            func claimLoop() {
                later(Double.random(in: 4.0...6.0)) { [weak self] in
                    guard let self, self.party.stage == .battle, let c = host.debugUnclaimedWord else { return }
                    self.partyClaim(word: c.word, cells: c.cells)
                    claimLoop()
                }
            }
            claimLoop()
        default:
            break
        }
    }
    #endif
}
