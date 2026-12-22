import SwiftUI

@MainActor
final class MultiplayerViewModel: ObservableObject {
    enum Role { case undecided, host, client }
    enum Phase { case roleSelect, browsing, lobby, playing, results }

    /// Host + guests per session.
    static let maxPlayers = MultiplayerService.maxPeers

    @Published var phase: Phase = .roleSelect
    @Published private(set) var role: Role = .undecided
    @Published var playerName: String
    @Published private(set) var players: [PlayerInfo] = []
    @Published private(set) var discoveredHosts: [MultiplayerService.DiscoveredHost] = []
    @Published var connectingToHost: MultiplayerService.DiscoveredHost?
    /// Guest only: why the session ended under us (host left, game already
    /// running). The lobby view shows it and leaves.
    @Published var sessionEndedMessage: String?

    /// Theme ids picked in the room; empty = Mixed (all themes). More than one
    /// = a multi-theme game.
    @Published private(set) var selectedThemeIDs: [String] = []
    @Published var questionCount: Int = 8

    // Party modes (Duel, Tug of War, Word Battle) — see PartyHost / PartyModels.
    @Published private(set) var mode: PartyMode = .classic
    @Published private(set) var draft = true
    @Published var partyPlayers: [PartyPlayer] = []
    @Published var party = PartyState()
    private var partyHost: PartyHost?
    /// hello `v` per player id; missing = an older WordQuest (Classic only).
    private var versions: [String: Int] = [:]

    @Published private(set) var questions: [NetworkQuestion] = []
    @Published private(set) var currentIndex = 0
    @Published private(set) var timePerQuestion = 15
    @Published private(set) var timeRemaining = 15
    @Published private(set) var selectedAnswer: Int?
    @Published private(set) var hasAnswered = false
    @Published private(set) var revealedCorrectIndex: Int?
    @Published private(set) var scores: [PlayerScore] = []
    @Published private(set) var themeForGame: GameTheme?

    let myID: String
    private var service: MultiplayerService?
    private var fullQuestions: [TriviaQuestion] = []
    private var answersThisQuestion: [String: (index: Int, elapsedMs: Int)] = [:]
    private var questionStartedAt: Date?
    private var timer: Timer?
    private var cumulativeScores: [String: PlayerScore] = [:]
    private var peerIDMap: [MultiplayerService.Peer: String] = [:]
    private var isResolvingQuestion = false
    /// Bumped by leaveGame() so a pending "next question" step from the game
    /// that was just left can't run afterwards (it used to reopen Results).
    private var gameGeneration = 0

    init() {
        if let stored = UserDefaults.standard.string(forKey: "wq.player.id") {
            myID = stored
        } else {
            let new = UUID().uuidString
            UserDefaults.standard.set(new, forKey: "wq.player.id")
            myID = new
        }
        #if os(iOS)
        playerName = UserDefaults.standard.string(forKey: "wq.player.name") ?? UIDevice.current.name
        #else
        playerName = UserDefaults.standard.string(forKey: "wq.player.name") ?? "Player"
        #endif
    }

    /// What other players see. The text field keeps exactly what was typed
    /// (`playerName`), so spaces and an empty field work while editing.
    private var publicName: String {
        let trimmed = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Player" : trimmed
    }

    func savePlayerName() {
        UserDefaults.standard.set(publicName, forKey: "wq.player.name")
    }

    private func setupService() {
        let s = MultiplayerService(displayName: "\(publicName)#\(myID.prefix(4))")
        s.onPeerConnected = { [weak self] peer in self?.handlePeerConnected(peer) }
        s.onPeerDisconnected = { [weak self] peer in self?.handlePeerDisconnected(peer) }
        s.onReceive = { [weak self] message, peer in self?.handleMessage(message, from: peer) }
        s.onHostDiscovered = { [weak self] host in
            guard let self, !self.discoveredHosts.contains(where: { $0.id == host.id }) else { return }
            self.discoveredHosts.append(host)
        }
        s.onHostLost = { [weak self] host in
            self?.discoveredHosts.removeAll { $0.id == host.id }
        }
        service = s
    }

    // MARK: - Host

    func startHosting() {
        role = .host
        setupService()
        service?.startHosting()
        players = [PlayerInfo(id: myID, name: publicName)]
        partyHost = PartyHost(hostId: myID, hostName: publicName) { [weak self] msg in
            guard let self else { return }
            self.service?.send(.party(msg))
            self.applyParty(msg)
        }
        partyHost?.update { $0.themeIds = selectedThemeIDs }
        phase = .lobby
    }

    func startGame() {
        guard role == .host, let service else { return }
        if mode != .classic {
            guard startProblem == nil, let partyHost else { return }
            partyHost.sync(humans: players)
            partyHost.start()
            return
        }
        let theme = classicTheme
        let qs = LevelCatalog.randomQuestions(themeIDs: selectedThemeIDs, count: questionCount)
        guard !qs.isEmpty else { return }
        fullQuestions = qs
        themeForGame = theme
        questions = qs.map { NetworkQuestion(text: $0.text, options: $0.options) }
        timePerQuestion = 15
        scores = [] // a rematch starts from zero, not from last game's scoreboard
        cumulativeScores = Dictionary(uniqueKeysWithValues: players.map { ($0.id, PlayerScore(id: $0.id, name: $0.name, score: 0, correctCount: 0)) })

        service.send(.gameStart(questions: questions, timePerQuestion: timePerQuestion, theme: theme))
        phase = .playing
        beginQuestion(0)
    }

    private func beginQuestion(_ index: Int) {
        isResolvingQuestion = false
        currentIndex = index
        selectedAnswer = nil
        hasAnswered = false
        revealedCorrectIndex = nil
        answersThisQuestion = [:]
        questionStartedAt = Date()
        timeRemaining = timePerQuestion
        service?.send(.questionStart(index: index))
        startLocalTimer()
    }

    private func startLocalTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.timeRemaining > 0 { self.timeRemaining -= 1 }
                // Resolve on the tick that reaches 0; waiting one more tick made
                // every question last 16 s.
                if self.timeRemaining <= 0 {
                    self.timer?.invalidate()
                    if self.role == .host { self.finishQuestion() }
                }
            }
        }
    }

    private func finishQuestion() {
        guard role == .host, currentIndex < fullQuestions.count else { return }
        // The last answer arriving and the timer expiring can both land on the
        // same question; without this the round would be scored twice and the
        // 3-second advance scheduled twice, skipping a question.
        guard !isResolvingQuestion else { return }
        isResolvingQuestion = true
        timer?.invalidate()
        let correctIndex = fullQuestions[currentIndex].correctIndex
        let points = fullQuestions[currentIndex].difficulty.points

        for player in players {
            guard var score = cumulativeScores[player.id] else { continue }
            if let answer = answersThisQuestion[player.id], answer.index == correctIndex {
                let remainingMs = max(0, timePerQuestion * 1000 - answer.elapsedMs)
                score.score += points + (remainingMs / 1000) * 5
                score.correctCount += 1
            }
            cumulativeScores[player.id] = score
        }

        let scoresArray = Array(cumulativeScores.values).sorted { $0.score > $1.score }
        scores = scoresArray
        revealedCorrectIndex = correctIndex
        service?.send(.questionResult(index: currentIndex, correctIndex: correctIndex, scores: scoresArray))

        let generation = gameGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.gameGeneration == generation, self.role == .host else { return }
            let next = self.currentIndex + 1
            if next >= self.fullQuestions.count {
                self.service?.send(.gameOver(scores: scoresArray))
                self.phase = .results
                self.checkChampionAchievement(scoresArray)
            } else {
                self.beginQuestion(next)
            }
        }
    }

    private func hostReceivedAnswer(playerID: String, questionIndex: Int, answerIndex: Int) {
        guard role == .host, questionIndex == currentIndex, currentIndex < fullQuestions.count,
              players.contains(where: { $0.id == playerID }),
              answersThisQuestion[playerID] == nil, // first answer counts; no changing it
              fullQuestions[currentIndex].options.indices.contains(answerIndex) else { return }
        // Elapsed time is derived from the host's own receipt clock rather than
        // trusting the peer-reported value, since a modified client could
        // otherwise always claim elapsedMs = 0 for the maximum speed bonus.
        let elapsed = Date().timeIntervalSince(questionStartedAt ?? Date())
        let elapsedMs = min(max(Int(elapsed * 1000), 0), timePerQuestion * 1000)
        answersThisQuestion[playerID] = (answerIndex, elapsedMs)
        finishIfEveryoneAnswered()
    }

    /// Checks the players still here, not the number of answers: someone who
    /// answered and then left must not count for a player who is still thinking.
    private func finishIfEveryoneAnswered() {
        guard players.allSatisfy({ answersThisQuestion[$0.id] != nil }) else { return }
        finishQuestion()
    }

    // MARK: - Client

    func startBrowsing() {
        role = .client
        setupService()
        service?.startBrowsing()
        phase = .browsing
    }

    #if DEBUG
    func debugJoin(address: String, port: UInt16) {
        role = .client
        setupService()
        phase = .browsing
        service?.debugConnect(address: address, port: port)
    }
    #endif

    func joinHost(_ host: MultiplayerService.DiscoveredHost) {
        connectingToHost = host
        service?.connect(to: host)
    }

    // MARK: - Shared

    func selectAnswer(_ index: Int) {
        guard !hasAnswered else { return }
        hasAnswered = true
        selectedAnswer = index
        if role == .host {
            hostReceivedAnswer(playerID: myID, questionIndex: currentIndex, answerIndex: index)
        } else {
            let elapsedMs = Int(Date().timeIntervalSince(questionStartedAt ?? Date()) * 1000)
            service?.send(.answer(playerID: myID, questionIndex: currentIndex, answerIndex: index, elapsedMs: elapsedMs))
        }
    }

    private func handlePeerConnected(_ peer: MultiplayerService.Peer) {
        service?.send(.hello(PlayerInfo(id: myID, name: publicName), version: MultiplayerMessage.partyVersion), to: [peer])
        // Not mid-game: a lobbyState would pull a late joiner into the room
        // before their hello is turned away.
        if role == .host, phase != .playing {
            broadcastLobby()
        }
    }

    private func handlePeerDisconnected(_ peer: MultiplayerService.Peer) {
        if role == .client {
            // A guest's only connection is the host's.
            connectingToHost = nil
            if sessionEndedMessage == nil, phase == .lobby || phase == .playing {
                sessionEndedMessage = "The host left the game."
            } else if sessionEndedMessage == nil, phase == .browsing, peerIDMap[peer] != nil {
                sessionEndedMessage = "Lost the connection to the host."
            }
            peerIDMap[peer] = nil
            return
        }
        guard let id = peerIDMap[peer] else { return }
        peerIDMap[peer] = nil
        // The same player may already be back on a new connection (rejoined
        // before the old socket timed out); keep them in that case.
        guard !peerIDMap.values.contains(id) else { return }
        players.removeAll { $0.id == id }
        if role == .host {
            partyHost?.remove(id)
            broadcastLobby()
            // If they were the only one left to answer, don't wait out the clock.
            if mode == .classic, phase == .playing { finishIfEveryoneAnswered() }
        }
    }

    private func broadcastLobby() {
        service?.send(.lobbyState(players: players, hostID: myID, questionCount: questionCount))
    }

    private func handleMessage(_ message: MultiplayerMessage, from peer: MultiplayerService.Peer) {
        switch message {
        case .hello(let info, let version):
            if role == .host, phase == .playing, !players.contains(where: { $0.id == info.id }) {
                // Mid-game joiners never get the questions and stall every
                // round; turn them away (playerLeft with their own id tells
                // them why) and let them in from the room or results screen.
                service?.send(.playerLeft(playerID: info.id), to: [peer])
                let s = service
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { s?.disconnect(peer) }
                return
            }
            peerIDMap[peer] = info.id
            versions[info.id] = version ?? 1
            if role == .host, !players.contains(where: { $0.id == info.id }) {
                players.append(info)
                // Defensive: if this hello arrives after startGame() already
                // snapshotted cumulativeScores, seed an entry so a mid-game
                // (re)join isn't silently unscored for the rest of the round.
                if cumulativeScores[info.id] == nil {
                    cumulativeScores[info.id] = PlayerScore(id: info.id, name: info.name, score: 0, correctCount: 0)
                }
                broadcastLobby()
            }
            if role == .host, partyHost?.isInLobby == true {
                partyHost?.sync(humans: players)
            }
        case .lobbyState(let ps, _, let count):
            guard role == .client else { return }
            players = ps
            questionCount = count
            // Only the first lobbyState moves a guest into the room; later ones
            // (sent whenever someone joins) must not pull them out of a game.
            if phase == .browsing || phase == .roleSelect { phase = .lobby }
        case .gameStart(let qs, let time, let theme):
            questions = qs
            timePerQuestion = time
            themeForGame = theme
            scores = []
            phase = .playing
        case .questionStart(let index):
            currentIndex = index
            selectedAnswer = nil
            hasAnswered = false
            revealedCorrectIndex = nil
            questionStartedAt = Date()
            timeRemaining = timePerQuestion
            startLocalTimer()
        case .answer(_, let qIndex, let answerIndex, _):
            // Score the player this connection said hello as, not the id in the
            // message, so a guest can't answer for someone else.
            guard let id = peerIDMap[peer] else { return }
            hostReceivedAnswer(playerID: id, questionIndex: qIndex, answerIndex: answerIndex)
        case .questionResult(let index, let correctIndex, let newScores):
            guard index == currentIndex else { return }
            revealedCorrectIndex = correctIndex
            scores = newScores
        case .gameOver(let finalScores):
            scores = finalScores
            phase = .results
            checkChampionAchievement(finalScores)
        case .playerLeft(let id):
            if role == .client, id == myID, phase == .browsing || phase == .lobby {
                sessionEndedMessage = "That game has already started. Try again when it's back in the room."
                return
            }
            players.removeAll { $0.id == id }
        case .party(let msg):
            if role == .host {
                guard let id = peerIDMap[peer] else { return }
                partyHost?.handle(msg, from: id)
            } else {
                applyParty(msg)
            }
        }
    }

    private func checkChampionAchievement(_ finalScores: [PlayerScore]) {
        guard finalScores.count > 1, finalScores.first?.id == myID else { return }
        GameCenterManager.shared.reportAchievement(GameCenterManager.AchievementID.multiplayerChampion)
    }

    // MARK: - Party plumbing (needs the private state above)

    func versionOf(_ id: String) -> Int? { versions[id] }

    #if DEBUG
    var debugHost: PartyHost? { partyHost }
    #endif

    func partyHostStartProblem(outdated: [String]) -> String? {
        partyHost?.startProblem(outdated: outdated)
    }

    func updatePartySettings(_ change: (inout PartyHost.Settings) -> Void) {
        guard let partyHost else { return }
        partyHost.update(change)
    }

    func setSelectedThemes(_ ids: [String]) { selectedThemeIDs = ids }

    func setPartySettings(mode: PartyMode, themeIds: [String], draft: Bool) {
        self.mode = mode
        self.draft = draft
        self.selectedThemeIDs = themeIds
    }

    func addBot() { partyHost?.addBot() }
    func removeBot(_ id: String) { partyHost?.removeBot(id) }
    func moveToTeam(_ id: String, _ team: Int) { partyHost?.setTeam(id, team) }

    func sendParty(_ msg: PartyMsg) {
        if role == .host { partyHost?.handle(msg, from: myID) } else { service?.send(.party(msg)) }
    }

    func setPhasePlaying() { phase = .playing }

    /// Converts the party result into the classic `scores` list so the existing
    /// results screen (ranking, share card, Game Center) works unchanged.
    func finishPartyMatch(_ msg: PartyMsg) {
        let stats = Dictionary(uniqueKeysWithValues: (msg.stats ?? []).map { ($0.playerId, $0) })
        scores = partyPlayers.map { p in
            PlayerScore(id: p.id, name: p.name, score: party.scores[p.id] ?? 0,
                        correctCount: stats[p.id].map { mode.isWordSearch ? $0.words : $0.correct } ?? 0)
        }
        .sorted { $0.score > $1.score }
        phase = .results
        let iWon = mode == .duel || mode == .race ? msg.winnerId == myID : (msg.winnerTeam ?? -1) == myTeam
        if iWon, partyPlayers.contains(where: { !$0.isBot && $0.id != myID }) {
            GameCenterManager.shared.reportAchievement(GameCenterManager.AchievementID.multiplayerChampion)
        }
    }

    /// Host: return everyone from the results screen to the room to change mode/teams.
    func backToRoom() {
        guard role == .host else { return }
        partyHost?.stop()
        partyHost?.sync(humans: players)
        phase = .lobby
        broadcastLobby()
        service?.send(.party(.make("room") {
            $0.players = partyHost?.players
            $0.mode = mode
            $0.themeIds = selectedThemeIDs
            $0.draft = draft
            $0.reason = "lobby"
        }))
    }

    var isHost: Bool { role == .host }
    var myScore: PlayerScore? { scores.first { $0.id == myID } }
    var myRank: Int? {
        guard let idx = scores.firstIndex(where: { $0.id == myID }) else { return nil }
        return idx + 1
    }
    var currentQuestion: NetworkQuestion? {
        currentIndex < questions.count ? questions[currentIndex] : nil
    }
    var totalQuestions: Int { questions.count }
    var connectedCount: Int { players.count }

    func leaveGame() {
        timer?.invalidate()
        partyHost?.stop()
        partyHost = nil
        party = PartyState()
        partyPlayers = []
        versions = [:]
        mode = .classic
        service?.disconnect()
        service = nil
        phase = .roleSelect
        role = .undecided
        players = []
        scores = []
        questions = []
        discoveredHosts = []
        peerIDMap = [:]
        answersThisQuestion = [:]
        cumulativeScores = [:]
        isResolvingQuestion = false
        gameGeneration += 1
        fullQuestions = []
        currentIndex = 0
        connectingToHost = nil
    }

    deinit {
        timer?.invalidate()
    }
}
