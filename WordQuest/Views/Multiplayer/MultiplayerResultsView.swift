import SwiftUI

struct MultiplayerResultsView: View {
    @ObservedObject var vm: MultiplayerViewModel
    let onLeave: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.yellow)
                        .symbolEffect(.bounce, value: vm.scores.count)
                    Text("Game Over")
                        .font(.system(.title, design: .rounded, weight: .heavy))
                    if let headline = partyHeadline {
                        Text(headline)
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(partyHeadlineColor)
                    }
                    if vm.mode.isTeamMode {
                        HStack(spacing: 12) {
                            ForEach(0..<2, id: \.self) { team in
                                VStack(spacing: 2) {
                                    Text(PartyTeams.names[team])
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color(hex: PartyTeams.colors[team]))
                                    Text("\(vm.teamScore(team))")
                                        .font(.system(.title2, design: .rounded, weight: .heavy))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color(hex: PartyTeams.colors[team]).opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 4)
                    }
                    if let rank = vm.myRank {
                        Text("You finished #\(rank) of \(vm.scores.count)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if vm.myScore != nil {
                        ShareCardButton(card: .multiplayer(rank: vm.myRank ?? 1, scores: vm.scores, myID: vm.myID)) {
                            Label("Share Result", systemImage: "square.and.arrow.up")
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.purple.opacity(0.12))
                                .foregroundStyle(.purple)
                                .clipShape(Capsule())
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.top, 24)

                VStack(spacing: 0) {
                    ForEach(Array(vm.scores.enumerated()), id: \.element.id) { index, entry in
                        HStack(spacing: 12) {
                            rankBadge(index + 1)
                            Text(entry.name)
                                .font(.system(.body, design: .rounded, weight: .semibold))
                            if entry.id == vm.myID {
                                Text("(You)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(entry.score)")
                                .font(.system(.body, design: .rounded, weight: .heavy))
                        }
                        .padding()
                        .background(entry.id == vm.myID ? Color.purple.opacity(0.08) : Color.clear)

                        if index < vm.scores.count - 1 {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal)

                VStack(spacing: 12) {
                    if vm.isHost {
                        if let problem = vm.startProblem {
                            Text(problem)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                        }
                        Button {
                            vm.startGame()
                        } label: {
                            Label("Play Again", systemImage: "arrow.counterclockwise")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(LinearGradient(colors: [Color(hex: "#118AB2"), Color(hex: "#073B4C")], startPoint: .leading, endPoint: .trailing))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .opacity(vm.startProblem == nil ? 1 : 0.45)
                        }
                        .disabled(vm.startProblem != nil)
                        Button {
                            vm.backToRoom()
                        } label: {
                            Label("Change Mode or Teams", systemImage: "slider.horizontal.3")
                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color(.secondarySystemGroupedBackground))
                                .foregroundStyle(.primary)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                    } else {
                        Text("Waiting for the host to start a new round…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button(role: .destructive, action: onLeave) {
                        Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
    }

    private var partyHeadline: String? {
        guard vm.mode != .classic, let r = vm.party.result else { return nil }
        if r.reason == "left" && vm.mode == .duel { return "Your rival left the game" }
        if vm.mode == .duel {
            if r.winnerId == vm.myID { return "You won the duel!" }
            if r.winnerId == "" { return "It's a draw!" }
            return "\(vm.partyPlayer(r.winnerId)?.name ?? "Your rival") won the duel"
        }
        if vm.mode == .race {
            if r.winnerId == vm.myID { return "You won the race!" }
            if r.winnerId == "" || r.winnerId == nil { return "It's a tie at the top!" }
            return "\(vm.partyPlayer(r.winnerId)?.name ?? "A rival") won the race"
        }
        guard let w = r.winnerTeam, w >= 0 else { return "It's a draw!" }
        return w == vm.myTeam ? "Your team won!" : "\(PartyTeams.names[w]) won"
    }

    private var partyHeadlineColor: Color {
        guard let r = vm.party.result else { return .primary }
        if vm.mode == .duel || vm.mode == .race { return r.winnerId == vm.myID ? .green : .secondary }
        guard let w = r.winnerTeam, w >= 0 else { return .secondary }
        return Color(hex: PartyTeams.colors[w])
    }

    private func rankBadge(_ rank: Int) -> some View {
        let symbol: String
        let color: Color
        switch rank {
        case 1: symbol = "1.circle.fill"; color = .yellow
        case 2: symbol = "2.circle.fill"; color = .gray
        case 3: symbol = "3.circle.fill"; color = .brown
        default: symbol = "\(rank).circle.fill"; color = .secondary
        }
        return Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(color)
    }
}
