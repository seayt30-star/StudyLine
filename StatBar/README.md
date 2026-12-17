# Stat Bar

Live player stats and the game clock in your Mac's menu bar.

- A **+** in the top bar, with your featured player's live line next to it, like `James 24 PTS · 8 REB · 6 AST · 4:32 - 3rd`.
- Click the **+** for a panel with a card for every player you follow: the score, the clock and their stats as big numbers. Live games show first.
- Click the pin on a card to keep that player in the top bar. Otherwise it shows whoever is playing now.
- Updates every 20 seconds while a game is on and every 5 minutes otherwise.
- Season averages under each live stat, green when the player is beating them.
- Settings (gear in the panel, or right-click the +): Open at Login, and "Show Stats Next to +" (turn it off if the notch hides the +).
- Leagues: NBA, NFL, MLB, NHL, WNBA, men's and women's college basketball, college football.

Stats come from ESPN's public scoreboard data. It's free and needs no account or key, but it isn't an official, documented service, so it can change. If it does, the fix goes in `Sources/ESPN.swift`.

## Build it (on a Mac)

```bash
cd ~/StudyLine && ./install.sh statbar
```

Needs macOS 13 or later and Apple's free developer tools (`xcode-select --install`).
