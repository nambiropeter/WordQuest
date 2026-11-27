import SwiftUI

/// In-game screen for the party modes. Built from the same pieces as
/// `MultiplayerGameView` (score capsules, timer bar, question card, option
/// rows) so it looks like the rest of WordQuest's multiplayer.
struct PartyGameView: View {
    @ObservedObject var vm: MultiplayerViewModel

    private var theme: GameTheme {
        switch vm.party.stage {
        case .pick: return MultiplayerViewModel.mixedTheme
        case .roundIntro: return vm.theme(vm.party.roundInfo?.themeId)
        case .battle: return vm.selectedThemeIDs.count == 1 ? vm.theme(vm.selectedThemeIDs[0]) : MultiplayerViewModel.mixedTheme
        default: return vm.theme(vm.party.question?.themeId)
        }
    }

    var body: some View {
        ZStack {
            theme.gradient.opacity(0.12).ignoresSafeArea()

            VStack(spacing: 16) {
                scoreStrip
                if vm.mode == .tug { RopeBar(rope: vm.party.rope) }

                Group {
                    switch vm.party.stage {
                    case .pick: pickStage
                    case .roundIntro: roundIntro
                    case .question, .reveal: questionStage
                    case .roundEnd: roundEnd
                    case .battle: PartyBattleView(vm: vm)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)

                reactionBar
            }
            .padding()
        }
        .overlay(alignment: .top) { floatingReactions.padding(.top, 70) }
        .animation(.easeInOut(duration: 0.2), value: vm.party.stage)
    }

    // MARK: - Scores

    private var scoreStrip: some View {
        HStack(spacing: 8) {
            if vm.mode.isTeamMode {
                ForEach(0..<2, id: \.self) { team in
                    capsule(label: PartyTeams.names[team], score: vm.teamScore(team),
                            color: Color(hex: PartyTeams.colors[team]), mine: vm.myTeam == team)
                }
            } else if vm.mode == .race {
                // Up to 8 racers: scroll, leader first, each in their word colour.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(vm.partyPlayers.sorted { (vm.party.scores[$0.id] ?? 0) > (vm.party.scores[$1.id] ?? 0) }) { p in
                            capsule(label: p.name, score: vm.party.scores[p.id] ?? 0, color: vm.claimColor(p.id),
                                    mine: p.id == vm.myID)
                        }
                    }
                }
            } else {
                ForEach(vm.partyPlayers) { p in
                    capsule(label: p.name, score: vm.party.scores[p.id] ?? 0, color: theme.primaryColor,
                            mine: p.id == vm.myID, streak: vm.party.streaks[p.id] ?? 0,
                            gained: vm.party.stage == .reveal ? vm.party.reveal?.gained?[p.id] : nil)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func capsule(label: String, score: Int, color: Color, mine: Bool, streak: Int = 0, gained: Int? = nil) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.weight(.bold))
                .lineLimit(1)
            Text("\(score)")
                .font(.caption.weight(.heavy))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            if streak >= 2 {
                Label("\(streak)", systemImage: "flame.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
            }
            if let g = gained, g != 0 {
                Text(g > 0 ? "+\(g)" : "\(g)")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(g > 0 ? .green : .red)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(mine ? color.opacity(0.18) : Color(.secondarySystemGroupedBackground))
        .clipShape(Capsule())
        .animation(.spring, value: score)
    }

    // MARK: - Pick

    private var pickStage: some View {
        let pick = vm.party.pick
        let kind = PartyRoundKind(rawValue: pick?.roundKind ?? "") ?? .speed
        let mine = pick?.chooserId == vm.myID
        let chooser = vm.partyPlayer(pick?.chooserId)?.name ?? "Your rival"
        return VStack(spacing: 16) {
            PartyTimerBar(ends: vm.party.pickEnds, total: Double(pick?.seconds ?? 10), color: theme.primaryColor)
            Text("Round \((pick?.round ?? 0) + 1) · \(kind.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(mine ? "Pick the theme for this round" : "\(chooser) is picking the theme…")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(pick?.themeIds ?? [], id: \.self) { id in
                    let t = vm.theme(id)
                    Button { vm.partyPick(id) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: t.icon).font(.title2)
                            Text(t.name).font(.system(.subheadline, design: .rounded, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 96)
                        .foregroundStyle(.white)
                        .background(t.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .opacity(mine ? 1 : 0.55)
                    }
                    .buttonStyle(.plain)
                    .disabled(!mine)
                }
            }
        }
    }

    // MARK: - Round intro / end

    private var roundIntro: some View {
        let info = vm.party.roundInfo
        let kind = PartyRoundKind(rawValue: info?.roundKind ?? "") ?? .speed
        let t = vm.theme(info?.themeId)
        return VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(t.gradient).frame(width: 96, height: 96)
                Image(systemName: t.icon).font(.system(size: 42)).foregroundStyle(.white)
            }
            if vm.mode == .duel {
                Text("Round \((info?.round ?? 0) + 1) of 3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(kind.title)
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            Text(t.name)
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(.secondary)
            Text(kind.blurb)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            if (info?.multiplier ?? 1) > 1 {
                Text("Double Points")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.yellow.opacity(0.3))
                    .clipShape(Capsule())
            }
            Spacer()
        }
    }

    private var roundEnd: some View {
        let ranked = vm.partyPlayers.sorted { (vm.party.scores[$0.id] ?? 0) > (vm.party.scores[$1.id] ?? 0) }
        return VStack(spacing: 16) {
            Text("End of Round \((vm.party.roundInfo?.round ?? 0) + 1)")
                .font(.system(.title2, design: .rounded, weight: .heavy))
                .padding(.top, 24)
            VStack(spacing: 0) {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { i, p in
                    HStack {
                        Text(p.name).font(.system(.body, design: .rounded, weight: .semibold))
                        if p.id == vm.myID { Text("(You)").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text("\(vm.party.scores[p.id] ?? 0)").font(.system(.body, design: .rounded, weight: .heavy))
                    }
                    .padding()
                    if i < ranked.count - 1 { Divider() }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            Text("Next round starting…").font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: - Question

    private var questionStage: some View {
        Group {
            if let q = vm.party.question {
                let revealed = vm.party.stage == .reveal
                VStack(spacing: 16) {
                    if revealed {
                        Capsule().fill(Color.gray.opacity(0.15)).frame(height: 8)
                    } else if let ends = q.stealEnds {
                        PartyTimerBar(ends: ends, total: 6, color: .orange)
                    } else if let ends = q.buzzEnds {
                        PartyTimerBar(ends: ends, total: 6, color: .orange)
                    } else {
                        PartyTimerBar(ends: q.startedAt.addingTimeInterval(Double(q.seconds)), total: Double(q.seconds), color: theme.primaryColor)
                    }

                    Text("\(q.kind.title) · Question \(q.index + 1) of \(q.count) · \(theme.name)\(q.multiplier > 1 ? " · Double Points" : "")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    VStack(spacing: 20) {
                        Text(q.text)
                            .font(.system(.title3, design: .rounded, weight: .bold))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8)

                        VStack(spacing: 12) {
                            ForEach(Array(q.options.enumerated()), id: \.offset) { i, option in
                                optionButton(q, index: i, option: option, revealed: revealed)
                            }
                        }
                    }
                    .padding(20)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 24))

                    statusLine(q, revealed: revealed)

                    if q.kind == .steal && !revealed && q.buzzerId == nil {
                        Button { vm.partyBuzz() } label: {
                            Label("Buzz In", systemImage: "bell.fill")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(LinearGradient(colors: [Color(hex: "#118AB2"), Color(hex: "#073B4C")], startPoint: .leading, endPoint: .trailing))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
            }
        }
    }

    private func canAnswer(_ q: PartyState.Question, revealed: Bool) -> Bool {
        guard !revealed, q.myChoice == nil else { return false }
        if q.kind == .steal {
            return (q.buzzerId == vm.myID && q.stealerId == nil) || q.stealerId == vm.myID
        }
        return true
    }

    private func optionButton(_ q: PartyState.Question, index: Int, option: String, revealed: Bool) -> some View {
        let isSelected = q.myChoice == index
        let isCorrect = revealed && index == vm.party.reveal?.correct
        let pickedByMe = vm.party.reveal?.picks?[vm.myID] == index
        let pickers = vm.partyPlayers.filter { $0.id != vm.myID && vm.party.reveal?.picks?[$0.id] == index }.map(\.name)
        let crossedOut = q.disabled.contains(index)

        var background: Color {
            guard revealed else {
                return isSelected ? theme.primaryColor.opacity(0.2) : Color(.tertiarySystemGroupedBackground)
            }
            if isCorrect { return .green.opacity(0.25) }
            if isSelected || pickedByMe { return .red.opacity(0.25) }
            return Color(.tertiarySystemGroupedBackground)
        }

        return Button {
            vm.partyAnswer(index)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .multilineTextAlignment(.leading)
                        .strikethrough(crossedOut)
                    if revealed && !pickers.isEmpty {
                        Text(pickers.joined(separator: ", "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isCorrect {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if revealed && (isSelected || pickedByMe) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                }
            }
            .padding()
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .opacity(crossedOut ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!canAnswer(q, revealed: revealed) || crossedOut)
        .animation(.easeInOut(duration: 0.2), value: revealed)
    }

    @ViewBuilder
    private func statusLine(_ q: PartyState.Question, revealed: Bool) -> some View {
        let gained = vm.party.reveal?.gained?[vm.myID]
        if revealed {
            let text: String = {
                if let g = gained, g > 0 { return vm.mode == .tug ? "Correct! You pulled for your team" : "Correct! +\(g)" }
                if let g = gained, g < 0 { return "Wrong answer \(g)" }
                if vm.party.reveal?.picks?[vm.myID] != nil { return "Not quite" }
                return q.kind == .steal ? "No one got this one" : "Time's up"
            }()
            Text(text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle((gained ?? 0) > 0 ? .green : .secondary)
        } else if q.kind == .steal {
            let text: String = {
                if let s = q.stealerId {
                    return s == vm.myID ? "Your chance to steal! Pick the right answer." : "\(vm.partyPlayer(s)?.name ?? "Your rival") is trying to steal…"
                }
                if let b = q.buzzerId {
                    return b == vm.myID ? "You buzzed in! Answer now." : "\(vm.partyPlayer(b)?.name ?? "Your rival") buzzed in…"
                }
                return "Buzz in first to answer"
            }()
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        } else if q.myChoice != nil {
            HStack(spacing: 8) {
                ProgressView()
                Text("Waiting for other players… (\(q.locked.count)/\(vm.partyPlayers.count) answered)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        } else if !q.locked.isEmpty {
            Text("\(q.locked.count)/\(vm.partyPlayers.count) answered")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Reactions

    private var reactionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PartyReactions.all, id: \.id) { r in
                    Button { vm.partyReact(r.id) } label: {
                        Text(r.label)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var floatingReactions: some View {
        VStack(spacing: 6) {
            ForEach(vm.party.floating) { f in
                HStack(spacing: 6) {
                    Text(vm.partyPlayer(f.playerId)?.name ?? "")
                        .font(.caption.weight(.bold))
                    Text(f.text)
                        .font(.caption.weight(.heavy))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.regularMaterial)
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.1), radius: 6, y: 3)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: vm.party.floating.map(\.id))
    }
}

/// Same look as `MultiplayerGameView`'s timer bar, driven by a deadline.
struct PartyTimerBar: View {
    let ends: Date
    let total: Double
    let color: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let left = max(0, ends.timeIntervalSince(context.date))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.15))
                    Capsule()
                        .fill(left <= 3 ? Color.red : color)
                        .frame(width: geo.size.width * CGFloat(total > 0 ? left / total : 0))
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
        }
    }
}

/// Tug of War rope: the knot slides toward whichever team is winning.
struct RopeBar: View {
    let rope: Int

    var body: some View {
        let fraction = CGFloat(rope) / CGFloat(PartyHost.tugGoal)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                HStack(spacing: 0) {
                    Color(hex: PartyTeams.colors[0]).opacity(0.25)
                    Color(hex: PartyTeams.colors[1]).opacity(0.25)
                }
                .clipShape(Capsule())
                Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 2)
                Capsule().fill(Color.brown.opacity(0.7)).frame(height: 6).padding(.horizontal, 10)
                Circle()
                    .fill(rope < 0 ? Color(hex: PartyTeams.colors[0]) : rope > 0 ? Color(hex: PartyTeams.colors[1]) : Color.yellow)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .frame(width: 22, height: 22)
                    .offset(x: fraction * (w / 2 - 14))
                    .animation(.spring(response: 0.6, dampingFraction: 0.55), value: rope)
            }
        }
        .frame(height: 28)
    }
}
