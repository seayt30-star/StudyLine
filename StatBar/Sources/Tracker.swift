import Foundation

/// A player you follow.
struct TrackedPlayer: Codable, Identifiable, Hashable {
    let id: String          // ESPN player ID
    let name: String
    let shortName: String
    let leagueID: String
    let teamID: String
    let teamAbbreviation: String

    var league: League? { League.find(leagueID) }
}

/// What's happening with a player right now.
struct PlayerStatus {
    enum State { case noGame, upcoming, live, final }
    var state: State
    var matchup = ""     // like "LAL 88 @ BOS 91"
    var clock = ""       // like "4:32 - 3rd" or "Final"
    var stats = ""       // like "24 PTS · 8 REB · 6 AST"
    var shortStats = ""  // for the top bar
}

/// Keeps every followed player's stats up to date: every 20 seconds while a game is on,
/// every 5 minutes otherwise.
@MainActor
final class Tracker: ObservableObject {
    @Published private(set) var players: [TrackedPlayer] = []
    @Published private(set) var status: [String: PlayerStatus] = [:]
    /// This season's stats, by player ID. Fetched again every 6 hours.
    @Published private(set) var season: [String: ESPN.SeasonStats] = [:]
    private var seasonFetched: [String: Date] = [:]
    /// The player shown in the top bar (nil: whoever is playing now).
    @Published var pinnedID: String? {
        didSet { UserDefaults.standard.set(pinnedID, forKey: "pinnedPlayer"); onUpdate?() }
    }
    /// Show the live stat line next to the + (off: just the +, which takes the least room).
    @Published var showStatsInBar: Bool = UserDefaults.standard.object(forKey: "showStatsInBar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStatsInBar, forKey: "showStatsInBar"); onUpdate?() }
    }
    @Published private(set) var problem: String?
    @Published private(set) var lastUpdated: Date?

    var onUpdate: (() -> Void)?
    private var loop: Task<Void, Never>?
    private var wake: CheckedContinuation<Void, Never>?

    init() {
        if let data = UserDefaults.standard.data(forKey: "players"),
           let saved = try? JSONDecoder().decode([TrackedPlayer].self, from: data) {
            players = saved
        }
        pinnedID = UserDefaults.standard.string(forKey: "pinnedPlayer")
    }

    // MARK: Followed players

    func add(_ player: TrackedPlayer) {
        guard !players.contains(where: { $0.id == player.id && $0.leagueID == player.leagueID }) else { return }
        players.append(player)
        save()
        refreshNow()
    }

    func remove(_ player: TrackedPlayer) {
        players.removeAll { $0.id == player.id && $0.leagueID == player.leagueID }
        status[player.id] = nil
        season[player.id] = nil
        seasonFetched[player.id] = nil
        if pinnedID == player.id { pinnedID = nil }
        save()
        onUpdate?()
    }

    func move(from source: IndexSet, to destination: Int) {
        players.move(fromOffsets: source, toOffset: destination)
        save()
        onUpdate?()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(players) { UserDefaults.standard.set(data, forKey: "players") }
    }

    /// The player for the top bar: the pinned one, else the first one playing now.
    var featured: TrackedPlayer? {
        if let pinnedID, let pinned = players.first(where: { $0.id == pinnedID }) { return pinned }
        return players.first { status[$0.id]?.state == .live }
            ?? players.first { status[$0.id]?.state == .final }
            ?? players.first { status[$0.id]?.state == .upcoming }
            ?? players.first
    }

    var anyLive: Bool { status.values.contains { $0.state == .live } }

    // MARK: Updating

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let seconds: UInt64 = self.anyLive ? 20 : 300
                await self.sleep(seconds)
            }
        }
    }

    private var wantsRefresh = false
    private var sleepNumber = 0

    /// Updates right away (or as soon as the update that's running now finishes).
    func refreshNow() {
        if let wake {
            self.wake = nil
            wake.resume()
        } else {
            wantsRefresh = true
        }
    }

    private func sleep(_ seconds: UInt64) async {
        if wantsRefresh { wantsRefresh = false; return }
        sleepNumber += 1
        let number = sleepNumber
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            wake = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                // Only end this sleep, not a later one.
                guard let self, self.sleepNumber == number, let wake = self.wake else { return }
                self.wake = nil
                wake.resume()
            }
        }
    }

    private func refresh() async {
        let leagues = Set(players.map(\.leagueID)).compactMap(League.find)
        var newStatus: [String: PlayerStatus] = [:]
        var failure: String?

        for league in leagues {
            do {
                let games = try await ESPN.games(in: league)
                var boxScores: [String: [String: [ESPN.StatGroup]]] = [:]
                for player in players where player.leagueID == league.id {
                    guard let game = games.first(where: { $0.teams.contains { $0.id == player.teamID } }) else {
                        newStatus[player.id] = PlayerStatus(state: .noGame, clock: "No game today")
                        continue
                    }
                    var s = PlayerStatus(state: .upcoming, clock: game.clock)
                    let started = game.state == "in" || game.state == "post"
                    s.matchup = game.teams.map { started ? "\($0.abbreviation) \($0.score)" : $0.abbreviation }
                        .joined(separator: " @ ")
                    if started {
                        s.state = game.state == "in" ? .live : .final
                        if boxScores[game.id] == nil {
                            boxScores[game.id] = try await ESPN.boxScore(in: league, gameID: game.id)
                        }
                        let groups = boxScores[game.id]?[player.id] ?? []
                        let played = groups.contains { !$0.values.isEmpty }
                        s.stats = played ? ESPN.summary(groups, league: league) : "Hasn't played yet"
                        s.shortStats = played ? ESPN.summary(groups, league: league, short: true) : "0 so far"
                    }
                    newStatus[player.id] = s
                }
            } catch {
                failure = error.localizedDescription
                // Keep showing the last stats we had for this league.
                for player in players where player.leagueID == league.id {
                    if let old = status[player.id] { newStatus[player.id] = old }
                }
            }
        }

        status = newStatus
        problem = failure
        lastUpdated = Date()
        onUpdate?()
        await refreshSeasons()
    }

    /// Season stats change at most once a game, so they're fetched rarely.
    private func refreshSeasons() async {
        var changed = false
        for player in players {
            guard let league = player.league else { continue }
            if let fetched = seasonFetched[player.id], Date().timeIntervalSince(fetched) < 6 * 3600 { continue }
            seasonFetched[player.id] = Date()
            if let stats = try? await ESPN.season(in: league, athleteID: player.id) {
                season[player.id] = stats
                changed = true
            } else {
                seasonFetched[player.id] = Date().addingTimeInterval(-6 * 3600 + 600) // try again in 10 minutes
            }
        }
        if changed { onUpdate?() }
    }
}
