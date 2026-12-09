import SwiftUI

struct MultiplayerLobbyView: View {
    let initialTheme: GameTheme?
    /// Opened via a theme's With Others > Word Search: hosting starts in Word Race.
    let wordSearch: Bool
    @StateObject private var vm = MultiplayerViewModel()
    @EnvironmentObject private var router: Router
    @State private var appliedInitialTheme = false

    init(initialTheme: GameTheme? = nil, wordSearch: Bool = false) {
        self.initialTheme = initialTheme
        self.wordSearch = wordSearch
    }

    var body: some View {
        Group {
            switch vm.phase {
            case .roleSelect:
                roleSelectContent
            case .browsing:
                browsingContent
            case .lobby:
                MultiplayerRoomView(vm: vm)
            case .playing:
                if vm.mode == .classic {
                    MultiplayerGameView(vm: vm)
                } else {
                    PartyGameView(vm: vm)
                }
            case .results:
                MultiplayerResultsView(vm: vm, onLeave: leaveAndPop)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Local Multiplayer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if vm.phase != .roleSelect {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Leave", role: .destructive, action: leaveAndPop)
                }
            }
        }
        .alert("Game ended", isPresented: Binding(
            get: { vm.sessionEndedMessage != nil },
            set: { if !$0 { vm.sessionEndedMessage = nil } }
        )) {
            Button("OK") {
                vm.sessionEndedMessage = nil
                leaveAndPop()
            }
        } message: {
            Text(vm.sessionEndedMessage ?? "")
        }
        .onDisappear {
            if vm.phase != .roleSelect {
                vm.leaveGame()
            }
        }
        .onAppear {
            #if DEBUG
            // Test hook: `-screenshotRoute multiplayer -partyMode duel|tug|battle|race [-partyBots N] [-partyStart YES]`
            // hosts a room in that mode, fills it with bots and (optionally) starts.
            if let addr = UserDefaults.standard.string(forKey: "partyJoinAddress"), vm.phase == .roleSelect {
                let parts = addr.split(separator: ":")
                vm.debugJoin(address: String(parts[0]), port: UInt16(parts[1]) ?? 0)
            }
                        if UserDefaults.standard.bool(forKey: "partyJoin"), vm.phase == .roleSelect {
                vm.startBrowsing()
                Task { @MainActor in
                    while vm.discoveredHosts.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
                    vm.joinHost(vm.discoveredHosts[0])
                }
            }
                        if let raw = UserDefaults.standard.string(forKey: "partyMode"), let mode = PartyMode(rawValue: raw), vm.phase == .roleSelect {
                vm.startHosting()
                vm.setMode(mode)
                for id in (UserDefaults.standard.string(forKey: "partyThemes") ?? "").split(separator: ",") {
                    vm.toggleTheme(String(id))
                }
                let bots = UserDefaults.standard.object(forKey: "partyBots") == nil ? 1 : UserDefaults.standard.integer(forKey: "partyBots")
                for _ in 0..<(mode == .duel ? 1 : bots) { vm.addBot() }
                if UserDefaults.standard.bool(forKey: "partyStart") {
                    let wait = max(1.5, UserDefaults.standard.double(forKey: "partyStartAfter"))
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { vm.startGame() }
                }
            }
            #endif
            guard !appliedInitialTheme, let initialTheme else { return }
            appliedInitialTheme = true
            vm.toggleTheme(initialTheme.id)
        }
    }

    private func leaveAndPop() {
        vm.leaveGame()
        router.path.removeLast()
    }

    private var roleSelectContent: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 46))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: "#118AB2"), Color(hex: "#073B4C")], startPoint: .top, endPoint: .bottom))
                    Text("Play with friends nearby")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("No internet needed — everyone joins the same Wi-Fi network (or one phone's hotspot). Works between iPhone and Android. Up to \(MultiplayerViewModel.maxPlayers) players per game.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 8) {
                    Text("YOUR NAME")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    TextField("Player name", text: $vm.playerName)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: vm.playerName) { _, newValue in
                            vm.updatePlayerName(newValue)
                        }
                }
                .padding(.horizontal)

                VStack(spacing: 14) {
                    Button {
                        vm.startHosting()
                        if wordSearch { vm.setMode(.race) }
                    } label: {
                        Label("Host a Game", systemImage: "personalhotspot")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(LinearGradient(colors: [Color(hex: "#118AB2"), Color(hex: "#073B4C")], startPoint: .leading, endPoint: .trailing))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }

                    Button {
                        vm.startBrowsing()
                    } label: {
                        Label("Join a Game", systemImage: "magnifyingglass")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground))
                            .foregroundStyle(.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var browsingContent: some View {
        VStack(spacing: 20) {
            ProgressView()
                .padding(.top, 32)
            Text("Searching for nearby games…")
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(.secondary)

            if vm.discoveredHosts.isEmpty {
                Spacer()
                Text("Make sure a friend has tapped \"Host a Game\" and that you're both on the same Wi-Fi network or hotspot.\nLocal Network access must be allowed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            } else {
                List(vm.discoveredHosts, id: \.self) { peer in
                    Button {
                        vm.joinHost(peer)
                    } label: {
                        HStack {
                            Image(systemName: "personalhotspot")
                                .foregroundStyle(.blue)
                            Text(displayName(for: peer))
                                .font(.system(.body, design: .rounded, weight: .semibold))
                            Spacer()
                            if vm.connectingToHost == peer {
                                ProgressView()
                            } else {
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func displayName(for host: MultiplayerService.DiscoveredHost) -> String {
        String(host.name.split(separator: "#").first ?? Substring(host.name))
    }
}
