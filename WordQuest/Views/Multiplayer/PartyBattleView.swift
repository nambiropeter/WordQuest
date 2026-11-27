import SwiftUI

/// Word Battle / Word Race board: the same look as the single-player
/// `WordSearchGridView` (rounded letters, capsule highlights, capsule word
/// bank), with every claimed word coloured by the team (Battle) or the
/// player (Race) that found it.
struct PartyBattleView: View {
    @ObservedObject var vm: MultiplayerViewModel
    @State private var selection: [Int] = []
    @State private var startCell: Int?

    private let size = PartyGrid.size

    var body: some View {
        if let battle = vm.party.battle {
            VStack(spacing: 12) {
                PartyTimerBar(ends: battle.endsAt, total: Double(PartyHost.battleSeconds),
                              color: vm.claimColor(vm.myID))
                Text("\(battle.claims.count) of \(battle.words.count) words found · drag across a word to claim it")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                grid(battle)
                    .padding(8)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .layoutPriority(1)
                wordBank(battle)
            }
        }
    }

    private func grid(_ battle: PartyState.Battle) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let cell = side / CGFloat(size)
            let letters = battle.rows.map(Array.init)
            ZStack(alignment: .topLeading) {
                ForEach(Array(battle.claims.keys), id: \.self) { word in
                    if let claim = battle.claims[word] {
                        line(claim.cells, cell: cell,
                             color: vm.claimColor(claim.playerId).opacity(0.4))
                    }
                }
                if selection.count > 1 {
                    line(selection, cell: cell, color: vm.claimColor(vm.myID).opacity(0.5))
                }
                ForEach(0..<(size * size), id: \.self) { idx in
                    let r = idx / size, c = idx % size
                    Text(r < letters.count && c < letters[r].count ? String(letters[r][c]) : "")
                        .font(.system(size: cell * 0.46, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .frame(width: cell, height: cell)
                        .position(x: CGFloat(c) * cell + cell / 2, y: CGFloat(r) * cell + cell / 2)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if startCell == nil { startCell = cellAt(value.startLocation, cell: cell) }
                        guard let start = startCell else { return }
                        selection = straightLine(from: start, to: value.location, cell: cell)
                    }
                    .onEnded { _ in submit(battle) }
            )
            .onChange(of: selection.count) { old, new in
                if new > 1 && new != old { Haptics.selection() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func line(_ cells: [Int], cell: CGFloat, color: Color) -> some View {
        let first = cells.first ?? 0, last = cells.last ?? 0
        let x1 = CGFloat(first % size) * cell + cell / 2, y1 = CGFloat(first / size) * cell + cell / 2
        let x2 = CGFloat(last % size) * cell + cell / 2, y2 = CGFloat(last / size) * cell + cell / 2
        return Capsule()
            .fill(color)
            .frame(width: hypot(x2 - x1, y2 - y1) + cell, height: cell * 0.78)
            .rotationEffect(.radians(atan2(y2 - y1, x2 - x1)))
            .position(x: (x1 + x2) / 2, y: (y1 + y2) / 2)
    }

    private func cellAt(_ p: CGPoint, cell: CGFloat) -> Int? {
        let c = Int(p.x / cell), r = Int(p.y / cell)
        guard (0..<size).contains(r), (0..<size).contains(c) else { return nil }
        return r * size + c
    }

    /// Cells from `start` toward `point`, snapped to the nearest of 8 directions.
    private func straightLine(from start: Int, to point: CGPoint, cell: CGFloat) -> [Int] {
        let r0 = start / size, c0 = start % size
        let dx = point.x / cell - (CGFloat(c0) + 0.5)
        let dy = point.y / cell - (CGFloat(r0) + 0.5)
        let length = Int(max(abs(dx), abs(dy)).rounded())
        guard length > 0 else { return [start] }
        let octant = Int((atan2(dy, dx) / (.pi / 4)).rounded())
        let dirs = [(0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1)]
        let (dr, dc) = dirs[(octant + 8) % 8]
        var cells: [Int] = []
        for k in 0...length {
            let r = r0 + dr * k, c = c0 + dc * k
            guard (0..<size).contains(r), (0..<size).contains(c) else { break }
            cells.append(r * size + c)
        }
        return cells
    }

    private func submit(_ battle: PartyState.Battle) {
        defer { startCell = nil; selection = [] }
        guard selection.count >= 3 else { return }
        let spelled = PartyGrid.spell(selection, rows: battle.rows)
        let reversed = String(spelled.reversed())
        if let word = battle.words.first(where: { $0 == spelled || $0 == reversed }), battle.claims[word] == nil {
            vm.partyClaim(word: word, cells: selection)
        } else {
            Haptics.error()
        }
    }

    private func wordBank(_ battle: PartyState.Battle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(battle.words, id: \.self) { word in
                    let claimer = vm.partyPlayer(battle.claims[word]?.playerId)
                    Text(word)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .strikethrough(claimer != nil)
                        .foregroundStyle(claimer != nil ? .secondary : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(claimer.map { vm.claimColor($0.id).opacity(0.2) } ?? Color(.secondarySystemBackground))
                        .clipShape(Capsule())
                }
            }
        }
    }
}
