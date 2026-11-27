import SwiftUI

struct MultiplayerRoomView: View {
    @ObservedObject var vm: MultiplayerViewModel

    private let questionCountOptions = [5, 8, 12]

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if vm.isHost {
                    hostControls
                } else {
                    guestHeader
                }

                if vm.mode.isTeamMode {
                    teamLists
                } else {
                    playerList
                }

                if vm.isHost && vm.mode != .classic && canAddBot {
                    Button {
                        vm.addBot()
                    } label: {
                        Label("Add a Bot", systemImage: "cpu")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground))
                            .foregroundStyle(.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }
            }
            .padding(.vertical, 16)
        }
    }

    private var canAddBot: Bool {
        vm.partyPlayers.count < (vm.mode == .duel ? 2 : MultiplayerViewModel.maxPlayers)
    }

    // MARK: - Guest

    private var guestHeader: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Waiting for the host to start the game…")
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Image(systemName: vm.mode.icon)
                Text(vm.mode.title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                Text("·").foregroundStyle(.secondary)
                Text(themeSummary).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(vm.mode.subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.top, 24)
    }

    private var themeSummary: String {
        switch vm.selectedThemeIDs.count {
        case 0: return "Mixed"
        case 1: return vm.theme(vm.selectedThemeIDs[0]).name
        default: return "\(vm.selectedThemeIDs.count) themes"
        }
    }

    // MARK: - Host

    private var hostControls: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("MODE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                Picker("Mode", selection: Binding(get: { vm.mode }, set: { vm.setMode($0) })) {
                    ForEach(PartyMode.allCases) { mode in
                        Text(mode.pickerTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                Text(vm.mode.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(vm.mode.isWordSearch ? "WORD THEMES" : "THEMES")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(vm.selectedThemeIDs.count > 1 ? "Multi-theme: \(vm.selectedThemeIDs.count) picked" : "Tap several to mix themes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        themeChip(theme: nil, label: "Mixed", icon: "sparkles")
                        ForEach(ContentStore.shared.themes) { theme in
                            themeChip(theme: theme, label: theme.name, icon: theme.icon)
                        }
                    }
                    .padding(.horizontal)
                }
            }

            if vm.mode == .classic {
                VStack(alignment: .leading, spacing: 10) {
                    Text("QUESTIONS")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)

                    Picker("Question Count", selection: $vm.questionCount) {
                        ForEach(questionCountOptions, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                }
            }

            if vm.mode == .duel {
                Toggle(isOn: Binding(get: { vm.draft }, set: { vm.setDraft($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Category Draft")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        Text("Players take turns picking each round's theme")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
            }

            VStack(spacing: 8) {
                if let problem = vm.startProblem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                Button {
                    vm.startGame()
                } label: {
                    Label("Start Game", systemImage: "play.fill")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(LinearGradient(colors: [Color(hex: "#118AB2"), Color(hex: "#073B4C")], startPoint: .leading, endPoint: .trailing))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .opacity(vm.startProblem == nil ? 1 : 0.45)
                }
                .disabled(vm.startProblem != nil)
                .padding(.horizontal)
            }
        }
    }

    private func themeChip(theme: GameTheme?, label: String, icon: String) -> some View {
        let isSelected = vm.isThemeSelected(theme?.id)
        return Button {
            vm.toggleTheme(theme?.id)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .frame(width: 68, height: 64)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(isSelected ? AnyShapeStyle(theme?.gradient ?? LinearGradient(colors: [Color(hex: "#7209B7"), Color(hex: "#EF476F")], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Players

    /// Classic shows every human; Duel shows the party roster (which can include a bot).
    private var listedPlayers: [(id: String, name: String, bot: Bool)] {
        if vm.mode == .classic || vm.partyPlayers.isEmpty {
            return vm.players.map { ($0.id, $0.name, false) }
        }
        return vm.partyPlayers.map { ($0.id, $0.name, $0.isBot) }
    }

    private var playerList: some View {
        let list = listedPlayers
        return VStack(alignment: .leading, spacing: 10) {
            Text("PLAYERS (\(list.count)/\(vm.mode == .duel ? 2 : MultiplayerViewModel.maxPlayers))")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal)

            if vm.isHost && vm.players.count >= MultiplayerViewModel.maxPlayers {
                Text("Session is full — this game supports up to \(MultiplayerViewModel.maxPlayers) players.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
            }

            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, player in
                    playerRow(id: player.id, name: player.name, bot: player.bot, tint: vm.mode == .race ? vm.claimColor(player.id) : .blue)
                    if index < list.count - 1 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal)
        }
    }

    private var teamLists: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<2, id: \.self) { team in
                let members = vm.partyPlayers.filter { $0.teamIndex == team }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Circle().fill(Color(hex: PartyTeams.colors[team])).frame(width: 10, height: 10)
                        Text("\(PartyTeams.names[team].uppercased()) (\(members.count))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if vm.myTeam != team {
                            Button("Join") { vm.setMyTeam(team) }
                                .font(.caption.weight(.bold))
                        }
                    }
                    .padding(.horizontal)

                    VStack(spacing: 0) {
                        if members.isEmpty {
                            Text("No one yet")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        ForEach(Array(members.enumerated()), id: \.element.id) { index, p in
                            playerRow(id: p.id, name: p.name, bot: p.isBot, tint: Color(hex: PartyTeams.colors[team]),
                                      swapTo: vm.isHost ? 1 - team : nil)
                            if index < members.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal)
                }
            }
            if vm.isHost {
                Text("Tap the arrows to move players between teams.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
        }
    }

    private func playerRow(id: String, name: String, bot: Bool, tint: Color, swapTo: Int? = nil) -> some View {
        HStack {
            Image(systemName: bot ? "cpu" : "person.crop.circle.fill")
                .foregroundStyle(tint)
            Text(name)
                .font(.system(.body, design: .rounded, weight: .semibold))
            if id == vm.myID {
                Text("(You)").font(.caption).foregroundStyle(.secondary)
            } else if bot {
                Text("(Bot)").font(.caption).foregroundStyle(.secondary)
            } else if vm.isHost && vm.mode != .classic && (vm.versionOf(id) ?? 1) < vm.mode.minVersion {
                Text("needs update").font(.caption).foregroundStyle(.orange)
            }
            Spacer()
            if let swapTo {
                Button { vm.moveToTeam(id, swapTo) } label: {
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if bot && vm.isHost {
                Button { vm.removeBot(id) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
    }
}
