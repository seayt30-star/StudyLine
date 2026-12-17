import SwiftUI

/// Pick a league and team, then add players to follow.
struct ManageView: View {
    @ObservedObject var tracker: Tracker

    @State private var leagueID = League.all[0].id
    @State private var teams: [ESPN.Team] = []
    @State private var teamID = ""
    @State private var roster: [ESPN.Athlete] = []
    @State private var search = ""
    @State private var loading = false
    @State private var problem: String?

    private var league: League { League.find(leagueID) ?? League.all[0] }

    var body: some View {
        HStack(spacing: 0) {
            following
                .frame(width: 260)
            Divider()
            addPlayers
                .frame(width: 360)
        }
        .frame(height: 480)
        .task(id: leagueID) { await loadTeams() }
        .task(id: teamID) { await loadRoster() }
    }

    // MARK: Players you follow

    private var following: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Following").font(.headline)
            if tracker.players.isEmpty {
                Text("Nobody yet. Pick a team on the right and click + next to a player.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            } else {
                List {
                    ForEach(tracker.players) { player in
                        HStack {
                            Text(player.league?.emoji ?? "")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(player.name)
                                Text("\(player.teamAbbreviation) · \(player.league?.name ?? "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                tracker.remove(player)
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .help("Stop following")
                        }
                    }
                    .onMove { tracker.move(from: $0, to: $1) }
                }
                .listStyle(.inset)
                Text("Drag to reorder.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }

    // MARK: Adding players

    private var addPlayers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add players").font(.headline)
            Picker("League", selection: $leagueID) {
                ForEach(League.all) { league in
                    Text("\(league.emoji) \(league.name)").tag(league.id)
                }
            }
            Picker("Team", selection: $teamID) {
                if teams.isEmpty { Text("Loading…").tag("") }
                ForEach(teams) { team in
                    Text(team.name).tag(team.id)
                }
            }
            .disabled(teams.isEmpty)
            TextField("Search players", text: $search)
                .textFieldStyle(.roundedBorder)

            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredRoster) { athlete in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(athlete.name)
                            Text([athlete.jersey.isEmpty ? "" : "#\(athlete.jersey)", athlete.position]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isFollowing(athlete) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button {
                                follow(athlete)
                            } label: {
                                Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                            }
                            .buttonStyle(.borderless)
                            .help("Follow \(athlete.name)")
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(14)
    }

    private var filteredRoster: [ESPN.Athlete] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return roster }
        return roster.filter { $0.name.lowercased().contains(query) }
    }

    private func isFollowing(_ athlete: ESPN.Athlete) -> Bool {
        tracker.players.contains { $0.id == athlete.id && $0.leagueID == leagueID }
    }

    private func follow(_ athlete: ESPN.Athlete) {
        guard let team = teams.first(where: { $0.id == teamID }) else { return }
        tracker.add(TrackedPlayer(id: athlete.id, name: athlete.name, shortName: athlete.shortName,
                                  leagueID: leagueID, teamID: team.id, teamAbbreviation: team.abbreviation))
    }

    private func loadTeams() async {
        teams = []
        roster = []
        teamID = ""
        problem = nil
        do {
            teams = try await ESPN.teams(in: league)
            teamID = teams.first?.id ?? ""
        } catch {
            problem = "Couldn't load teams. Check your internet connection. (\(error.localizedDescription))"
        }
    }

    private func loadRoster() async {
        guard !teamID.isEmpty else { return }
        loading = true
        problem = nil
        do {
            roster = try await ESPN.roster(in: league, teamID: teamID)
        } catch {
            roster = []
            problem = "Couldn't load this team's players. (\(error.localizedDescription))"
        }
        loading = false
    }
}
