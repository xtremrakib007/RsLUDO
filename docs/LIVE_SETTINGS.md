# Live settings: change the game without an app update

Open the game, sign in with the admin's Google account, then open **Admin** and look for **LIVE SETTINGS**. What you save reaches players who are online at once, and everyone else the next time they open the game. Players without internet keep the last settings they got, or the game's built-in ones.

| Card | What it does |
| --- | --- |
| Message on Home | Shows your title and text first in Home's banner for 1, 3 or 7 days, then goes away by itself. |
| Extra coins | Every match pays 2 or 3 times the coins for 1, 2 or 7 days. Online coins also count on the leaderboard. Cup prizes and coin tables never change. |
| Weekly challenge | Replaces this or next week's challenge: title, goal, how many and the coins. A changed goal starts at zero for everyone, and players who already claimed the old one can earn the new one. |
| Daily bonus and missions | The seven daily amounts, and mission coins 1, 2 or 3 times. |
| Switch a feature off | For when something is broken: voice chat, match chat, coin tables, joining cups, Snakes & Ladders online, 5 and 6 players online, weekly league (no points are counted while it is off), and the dice that rolls at once when tapped (off: it moves when the server answers, as before). Matches being played go on. |
| Separate matches | How many new online matches run apart from the main server: OFF, 5%, 25% or 100%. A busy or restarting main server does not stop those. Only for players with the new app, never for cups. Start with 5% and wait a few days. OFF is the way back; matches being played finish where they are. More in [MATCH_ROOMS.md](MATCH_ROOMS.md). |
| Ask players to update | Type the build number that is out on Google Play. Players with an older one are asked once per launch to update; they can still play. 0 asks nobody. Set it only after Google has approved the build. |

New screens, new games and other new code still need an app update through Google Play: Google does not allow apps to change their code any other way.

For developers: `server/src/live_settings.js` checks and keeps the settings, `scripts/autoload/live_settings.gd` checks them again and applies them, `scripts/ui/live_panel.gd` is the admin's screen. The messages are in `server/README.md`. The build number comes from `play-release.yml` (`rsludo/play/build`); web and test builds have none, so they never show the update reminder.
