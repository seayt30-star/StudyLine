import SwiftUI

/// The panel that opens when you click the + in the top bar.
struct PanelView: View {
    @ObservedObject var tracker: Tracker
    let openManage: () -> Void
    let quit: () -> Void
    @State private var opensAtLogin = LoginItem.isOn
    @State private var loginProblem: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            if tracker.players.isEmpty {
                emptyState
            } else {
                if tracker.players.count <= 3 {
                    cards
                } else {
                    ScrollView { cards }.frame(height: 480)
                }
            }
            Divider().opacity(0.5)
            footer
        }
        .frame(width: 360)
        .onAppear { opensAtLogin = LoginItem.isOn }
    }

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(sortedPlayers) { player in
                PlayerCard(player: player,
                           status: tracker.status[player.id],
                           season: tracker.season[player.id],
                           pinned: tracker.pinnedID == player.id,
                           togglePin: {
                               tracker.pinnedID = tracker.pinnedID == player.id ? nil : player.id
                           })
            }
        }
        .padding(12)
    }

    /// Live games first, then finished, then upcoming, then no game.
    private var sortedPlayers: [TrackedPlayer] {
        func rank(_ p: TrackedPlayer) -> Int {
            switch tracker.status[p.id]?.state {
            case .live: return 0
            case .final: return 1
            case .upcoming: return 2
            default: return 3
            }
        }
        return tracker.players.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Stat Bar").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if tracker.anyLive { LiveBadge() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var subtitle: String {
        let live = tracker.status.values.filter { $0.state == .live }.count
        if live > 0 { return "\(live) playing now · updates every 20 seconds" }
        if let updated = tracker.lastUpdated {
            return "Updated \(updated.formatted(date: .omitted, time: .shortened))"
        }
        return "Loading…"
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No players yet").font(.headline)
            Text("Add players to see their stats and game clock here and in the top bar.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Add Players", action: openManage)
                .buttonStyle(.borderedProminent)
        }
        .padding(28)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button(action: openManage) {
                Label("Players", systemImage: "person.2")
            }
            Button(action: { tracker.refreshNow() }) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            Menu {
                Toggle("Show Stats Next to +", isOn: $tracker.showStatsInBar)
                Toggle("Open at Login", isOn: Binding(
                    get: { opensAtLogin },
                    set: { on in
                        loginProblem = LoginItem.set(on)
                        opensAtLogin = LoginItem.isOn
                    }))
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            Spacer()
            if let problem = loginProblem ?? tracker.problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(problem)
            }
            Button(action: quit) {
                Label("Quit", systemImage: "power")
            }
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// One player: name, game, clock and their stats as big numbers.
struct PlayerCard: View {
    let player: TrackedPlayer
    let status: PlayerStatus?
    let season: ESPN.SeasonStats?
    let pinned: Bool
    let togglePin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(player.league?.emoji ?? "")
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.name).font(.system(.body, weight: .semibold))
                    Text(gameLine).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                clockBadge
                Button(action: togglePin) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(pinned ? "Shown in the top bar. Click to let Stat Bar choose." : "Show this player in the top bar")
            }

            if let groups = statGroups, !groups.isEmpty {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 4) {
                        if !group.title.isEmpty {
                            Text(group.title.uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            ForEach(Array(group.stats.enumerated()), id: \.offset) { _, stat in
                                StatTile(value: stat.value, label: stat.label,
                                         average: season?.perGame == true ? season?.value(for: stat.label) : nil)
                            }
                        }
                    }
                }
            } else if let note = noteText {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }

            if let seasonLine {
                HStack(spacing: 5) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                    Text(seasonLine).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(status?.state == .live ? Color.red.opacity(0.45) : Color.primary.opacity(0.08))
        )
    }

    private var gameLine: String {
        guard let status else { return player.teamAbbreviation }
        return status.matchup.isEmpty ? player.teamAbbreviation : status.matchup
    }

    @ViewBuilder
    private var clockBadge: some View {
        if let status {
            switch status.state {
            case .live:
                Text(status.clock)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.red.opacity(0.15)))
                    .foregroundStyle(.red)
            case .final:
                Text("Final").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            case .upcoming:
                Text(status.clock).font(.caption).foregroundStyle(.secondary)
            case .noGame:
                EmptyView()
            }
        }
    }

    /// Like "Season avg: 21.3 PTS · 8.1 REB · 5.2 AST".
    private var seasonLine: String? {
        guard let season, let league = player.league else { return nil }
        let sport = String(league.id.split(separator: "/").first ?? "")
        let summary = season.summary(sport: sport)
        guard !summary.isEmpty else { return nil }
        return (season.perGame ? "Season avg: " : "This season: ") + summary
    }

    private var noteText: String? {
        guard let status else { return "Loading…" }
        switch status.state {
        case .noGame: return "No game today"
        case .upcoming: return "Game hasn't started"
        default: return status.stats.isEmpty ? nil : status.stats
        }
    }

    /// Turns "Pass: 21/30 C/ATT · 245 YDS   Rush: 3 CAR" into groups of number tiles.
    private var statGroups: [(title: String, stats: [(value: String, label: String)])]? {
        guard let status, status.state == .live || status.state == .final,
              !status.stats.isEmpty, status.stats != "Hasn't played yet" else { return nil }
        return status.stats.components(separatedBy: "   ").map { part in
            var title = ""
            var body = part
            if let colon = part.range(of: ": ") {
                title = String(part[..<colon.lowerBound])
                body = String(part[colon.upperBound...])
            }
            let stats = body.components(separatedBy: " · ").compactMap { piece -> (value: String, label: String)? in
                guard let space = piece.lastIndex(of: " ") else { return nil }
                return (String(piece[..<space]), String(piece[piece.index(after: space)...]))
            }
            return (title, stats)
        }
    }
}

/// A big number with a small label under it.
struct StatTile: View {
    let value: String
    let label: String
    /// Their season average for this stat, if there is one.
    var average: String? = nil

    /// True when tonight's number is at or above their average.
    private var beatingAverage: Bool {
        guard let average, let now = Double(value), let avg = Double(average) else { return false }
        return now >= avg
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(beatingAverage ? Color.green : Color.primary)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            if let average {
                Text("avg \(average)")
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(beatingAverage ? Color.green : Color.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }
}

/// A small pulsing "LIVE" badge.
struct LiveBadge: View {
    @State private var dim = false

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 7, height: 7).opacity(dim ? 0.3 : 1)
            Text("LIVE").font(.caption2.weight(.bold)).foregroundStyle(.red)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}
