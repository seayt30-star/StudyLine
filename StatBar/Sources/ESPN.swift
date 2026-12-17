import Foundation

/// The leagues Stat Bar can follow.
struct League: Identifiable, Hashable {
    let id: String     // ESPN's path, like "basketball/nba"
    let name: String
    let emoji: String

    static let all: [League] = [
        League(id: "basketball/nba", name: "NBA", emoji: "🏀"),
        League(id: "football/nfl", name: "NFL", emoji: "🏈"),
        League(id: "baseball/mlb", name: "MLB", emoji: "⚾️"),
        League(id: "hockey/nhl", name: "NHL", emoji: "🏒"),
        League(id: "basketball/wnba", name: "WNBA", emoji: "🏀"),
        League(id: "basketball/mens-college-basketball", name: "Men's College Basketball", emoji: "🏀"),
        League(id: "basketball/womens-college-basketball", name: "Women's College Basketball", emoji: "🏀"),
        League(id: "football/college-football", name: "College Football", emoji: "🏈"),
    ]

    static func find(_ id: String) -> League? { all.first { $0.id == id } }
}

/// Reads ESPN's public scoreboard and box score data (free, no account or key).
/// This data isn't an official, documented service, so if ESPN changes it, this file is
/// the one place to fix.
enum ESPN {
    struct Team: Identifiable, Hashable {
        let id: String
        let abbreviation: String
        let name: String
    }

    struct Athlete: Identifiable, Hashable {
        let id: String
        let name: String
        let shortName: String
        let position: String
        let jersey: String
    }

    struct Game {
        let id: String
        let state: String          // "pre", "in" or "post"
        let clock: String          // like "4:32 - 3rd", "Final" or "7:30 PM EST"
        let teams: [GameTeam]      // away team first
    }

    struct GameTeam {
        let id: String
        let abbreviation: String
        let score: String
    }

    /// One group of a player's stats in a game, like "passing" or "rushing".
    struct StatGroup {
        let name: String
        let labels: [String]
        let values: [String]
    }

    enum Problem: LocalizedError {
        case http(Int), badData
        var errorDescription: String? {
            switch self {
            case .http(let code): return "ESPN didn't answer (error \(code)). Trying again soon."
            case .badData: return "ESPN sent something unexpected. Trying again soon."
            }
        }
    }

    private static let base = "https://site.api.espn.com/apis/site/v2/sports/"

    private static func get(_ path: String) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw Problem.badData }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem.http(http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Problem.badData }
        return json
    }

    // Small helpers for reading JSON safely.
    private static func dict(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    private static func list(_ value: Any?) -> [Any] { value as? [Any] ?? [] }
    private static func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    /// Every team in a league, A to Z.
    static func teams(in league: League) async throws -> [Team] {
        let json = try await get("\(league.id)/teams?limit=1000")
        let leagues = list(dict(list(json["sports"]).first)["leagues"])
        return list(dict(leagues.first)["teams"]).compactMap { entry -> Team? in
            let team = dict(dict(entry)["team"])
            let id = text(team["id"])
            guard !id.isEmpty else { return nil }
            return Team(id: id, abbreviation: text(team["abbreviation"]),
                        name: text(team["displayName"]).isEmpty ? text(team["name"]) : text(team["displayName"]))
        }
        .sorted { $0.name < $1.name }
    }

    /// A team's players.
    static func roster(in league: League, teamID: String) async throws -> [Athlete] {
        let json = try await get("\(league.id)/teams/\(teamID)/roster")
        // Some sports list players directly; others (like the NFL) group them by position.
        var people: [[String: Any]] = []
        for entry in list(json["athletes"]) {
            let item = dict(entry)
            if let group = item["items"] as? [Any] {
                people += group.map { dict($0) }
            } else {
                people.append(item)
            }
        }
        return people.compactMap { person -> Athlete? in
            let id = text(person["id"])
            guard !id.isEmpty else { return nil }
            let name = text(person["displayName"]).isEmpty ? text(person["fullName"]) : text(person["displayName"])
            return Athlete(id: id, name: name,
                           shortName: text(person["shortName"]).isEmpty ? name : text(person["shortName"]),
                           position: text(dict(person["position"])["abbreviation"]),
                           jersey: text(person["jersey"]))
        }
        .sorted { $0.name < $1.name }
    }

    /// Today's games (this week's for football).
    static func games(in league: League) async throws -> [Game] {
        let json = try await get("\(league.id)/scoreboard?limit=1000")
        return list(json["events"]).map { entry in
            let event = dict(entry)
            let status = dict(dict(event["status"])["type"])
            let competition = dict(list(event["competitions"]).first)
            let teams = list(competition["competitors"]).map { c -> (GameTeam, Bool) in
                let competitor = dict(c)
                let team = dict(competitor["team"])
                let id = text(team["id"]).isEmpty ? text(competitor["id"]) : text(team["id"])
                return (GameTeam(id: id, abbreviation: text(team["abbreviation"]),
                                 score: text(competitor["score"])),
                        text(competitor["homeAway"]) == "home")
            }
            .sorted { !$0.1 && $1.1 } // away team first, like "LAL @ BOS"
            .map(\.0)
            let state = text(status["state"])
            var clock = text(status["shortDetail"])
            if clock.isEmpty { clock = text(status["detail"]) }
            return Game(id: text(event["id"]), state: state, clock: clock, teams: teams)
        }
    }

    /// Everyone's stats in one game, by player ID.
    static func boxScore(in league: League, gameID: String) async throws -> [String: [StatGroup]] {
        let json = try await get("\(league.id)/summary?event=\(gameID)")
        var result: [String: [StatGroup]] = [:]
        for teamEntry in list(dict(json["boxscore"])["players"]) {
            for groupEntry in list(dict(teamEntry)["statistics"]) {
                let group = dict(groupEntry)
                let labels = list(group["labels"]).map { text($0) }
                let name = text(group["name"])
                for athleteEntry in list(group["athletes"]) {
                    let row = dict(athleteEntry)
                    let id = text(dict(row["athlete"])["id"])
                    guard !id.isEmpty else { continue }
                    let values = list(row["stats"]).map { text($0) }
                    result[id, default: []].append(StatGroup(name: name, labels: labels, values: values))
                }
            }
        }
        return result
    }

    // MARK: Season stats

    /// A player's stats this season. In basketball they're per-game averages; in other
    /// sports most are season totals (yards, goals, home runs).
    struct SeasonStats {
        let labels: [String]
        let values: [String]
        let perGame: Bool

        func value(for label: String) -> String? {
            guard let i = labels.firstIndex(of: label), i < values.count else { return nil }
            let v = values[i]
            return v.isEmpty || v == "--" ? nil : v
        }

        /// Like "21.3 PTS · 8.1 REB · 5.2 AST".
        func summary(sport: String) -> String {
            let wanted = ESPN.seasonFavorites[sport] ?? []
            var parts = wanted.compactMap { label in value(for: label).map { "\($0) \(label)" } }
            if parts.isEmpty {
                parts = zip(labels, values).filter { $0.0 != "GP" && !$0.1.isEmpty }.prefix(4).map { "\($0.1) \($0.0)" }
            }
            return parts.prefix(4).joined(separator: " · ")
        }
    }

    fileprivate static let seasonFavorites: [String: [String]] = [
        "basketball": ["PTS", "REB", "AST", "STL", "BLK"],
        "football": ["YDS", "TD", "INT", "REC", "CAR"],
        "hockey": ["G", "A", "PTS", "+/-"],
        "baseball": ["AVG", "HR", "RBI", "ERA", "W", "K"],
    ]

    /// This season's stats for one player, or nil if ESPN doesn't have them.
    static func season(in league: League, athleteID: String) async throws -> SeasonStats? {
        guard let url = URL(string: "https://site.web.api.espn.com/apis/common/v3/sports/\(league.id)/athletes/\(athleteID)/overview")
        else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem.http(http.statusCode) }
        let json = dict(try JSONSerialization.jsonObject(with: data))
        let statistics = dict(json["statistics"])
        let labels = list(statistics["labels"]).map { text($0) }
        // The first split is this season (the others are things like career totals).
        let values = list(dict(list(statistics["splits"]).first)["stats"]).map { text($0) }
        guard !labels.isEmpty, labels.count == values.count else { return nil }
        return SeasonStats(labels: labels, values: values, perGame: league.id.hasPrefix("basketball/"))
    }

    // MARK: Turning stats into short text

    /// The stats worth showing, in order. Anything a sport doesn't have is skipped.
    private static let favorites: [String: [String]] = [
        "basketball": ["PTS", "REB", "AST", "3PT", "STL", "BLK"],
        "football": ["C/ATT", "CAR", "REC", "YDS", "TD", "INT"],
        "hockey": ["G", "A", "S", "SV", "GA", "TOI"],
        "baseball": ["H-AB", "IP", "R", "HR", "RBI", "ER", "K"],
    ]

    private static let groupNames: [String: String] = [
        "passing": "Pass", "rushing": "Rush", "receiving": "Rec",
        "batting": "Bat", "pitching": "Pitch",
    ]

    /// Like "24 PTS · 8 REB · 6 AST · 3-7 3PT". Empty if they haven't played.
    static func summary(_ groups: [StatGroup], league: League, short: Bool = false) -> String {
        let sport = String(league.id.split(separator: "/").first ?? "")
        let wanted = favorites[sport] ?? []
        let limit = short ? 3 : 5
        let showGroupName = groups.filter { !$0.values.isEmpty }.count > 1
        var parts: [String] = []
        for group in groups where !group.values.isEmpty {
            var stats: [String] = []
            for label in wanted {
                guard let i = group.labels.firstIndex(of: label), i < group.values.count else { continue }
                let value = group.values[i]
                if value.isEmpty || value == "--" { continue }
                stats.append("\(value) \(label)")
                if stats.count == limit { break }
            }
            if stats.isEmpty {
                // A sport or group we don't know: show its first few stats.
                for (label, value) in zip(group.labels, group.values).prefix(limit) { stats.append("\(value) \(label)") }
            }
            let prefix = showGroupName ? (groupNames[group.name].map { "\($0): " } ?? "") : ""
            parts.append(prefix + stats.joined(separator: " · "))
        }
        return parts.joined(separator: short ? " | " : "   ")
    }
}
