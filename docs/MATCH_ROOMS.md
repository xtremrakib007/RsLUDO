# Matches on their own (PRD phases 3 and 4)

**State: built into the live server and the app, and switched off.** The admin decides how many of the new matches go ([below](#on-the-live-game-phase-4)). Until then the live server runs everything in one object, `GameHub`, as before.

## The decision

One Durable Object per match, named by its match id. It runs the *same* game server code as today (`server/src/game_server.js`) with a single room in it (`server/src/match_room.js`), so rules, dice, turn order, bots, timers, chat and voice cannot drift apart.

| Question | Answer |
| --- | --- |
| Who owns a match? | The object with that match id, from opening to clean-up. Cloudflare runs [at most one per name](https://developers.cloudflare.com/durable-objects/platform/known-issues/#global-uniqueness), so two copies cannot both save steps. |
| How does a player find it? | The match id is in the address `/match/<id>`. Nothing shared is asked on the way, for the first connection or for coming back. |
| Who gets in? | Only the players it was opened for. The hub makes one secret **ticket** per seat and gives the match only its hash. The ticket goes in the first message, never in the address. It opens one seat in one match and ends with it. (The first idea was a signed ticket. This needs no shared secret and is what guests already use to come back.) |
| What does it know? | Its own players' names, looks and blocks, and the settings at the start. No emails, passwords or coins. |
| What does it answer? | Rolls, moves, leaving, recovery, chat, voice, keep-alive. Everything else is refused, `REMATCH` too: new matches come from the hub. |
| What does it save? | Every step, before the players see it, as in phase 2. |
| How does it end? | The result is kept in the match and handed to the hub again and again until the hub has it. The hub first notes in the match's room that it is counted, and files it under the match id, so it counts once. The match empties its storage 10 minutes after the end, but never before the hand-over. |

## Sleep and restart

There is no timer running every second. The match works out when something is next due (a turn running out, a bot, a player gone too long) and sets one alarm. Between two events it can sleep while the players stay connected. Cloudflare [does not bill that time](https://developers.cloudflare.com/durable-objects/platform/pricing/#when-does-a-durable-object-incur-duration-charges).

After a sleep the clocks go on as they were, and chat and voice are still set. After a restart everyone was cut off, so the turn starts fresh and they have 90 seconds to come back, as today.

## Try it

`server/cloudflare/match_lab` is a Worker of its own, `rsludo-match-lab`, with its own storage. It opens at most 60 matches a day, because the free plan's daily allowance is shared with the live game.

```bash
cd server/cloudflare/match_lab
npx wrangler deploy --secrets-file lab.json   # {"LAB_KEY": "any long random text"}; never commit this file
curl -H "Authorization: Bearer $LAB_KEY" -d '{"matches":6,"seconds":36}' https://rsludo-match-lab.<account>.workers.dev/lab/play
```

It plays made-up matches (`server/tools/match_lab.js`), restarts one without warning, keeps one busy, leaves one alone, and checks that nobody misses a step and every result arrives once. The made-up players run in the same Worker but ask for a place in western Europe, and the matches for one in eastern North America. GitHub does not deploy this Worker: its Cloudflare token only reaches the live one, which is good.

## Results (31 December 2026, on Cloudflare)

Three runs of 7 matches with 4 players each, all checks passed. "The others" are 5 matches played at the same time. Times include the trip across the Atlantic.

| Roll or move in the others | p50 | p95 | Slowest |
| --- | --- | --- | --- |
| Quiet | 107 to 119 ms | 124 to 134 ms | 159 ms |
| While one match restarts | 107 to 119 ms | 124 to 134 ms | 160 ms |
| While one match is kept busy | 107 to 118 ms | 133 ms | 163 ms |
| (the busy one itself) | 492 to 785 ms | 669 to 889 ms | 889 ms |

- **Restart:** all four players were back after 0.3 to 0.4 s, at the very step they had seen (target: 5 s).
- **Sleep:** in the match nobody played, turns played themselves on time, it started again up to 3 times, and the connections stayed.
- **Results:** each arrived once.
- **Cost:** Cloudflare counted 3.6 GB-s for these matches so far (its numbers arrive late). Kept awake for the whole time they would have needed about 80. Each step writes about one row.

**What this does not show:** how many players the service can carry (phase 6), phones on real networks, or the real app.

## On the live game (phase 4)

**Switched off until the admin turns it on:** Admin > LIVE SETTINGS > **Separate matches**: OFF, 5%, 25% or 100% of the new matches. OFF is also the way back. Matches being played finish where they started.

| Step | What happens |
| --- | --- |
| A match starts | The hub decides: the admin's share, and only when every player's app can do it. It opens the match, takes the entries, and tells each app the match id and its ticket (`own` in `MATCH_STARTED`). |
| It does not open within 4 seconds | It is played on the hub as before, and so are the new ones of the next minute. |
| During the match | The app has two connections. Rolls, moves, chat and voice go to the match; friends, reports, sign-in and settings to the hub. Either one can drop without the other. |
| The app starts again | The hub names the match and the ticket again (`own` in `RESYNC`). Tickets are worked out from the match, the player and a secret key, so they are saved nowhere. |
| Someone leaves | Both are told. The hub frees the player at once; the match gives up the seat. |
| A block, a new name, a chat pause or a switched-off feature | The hub passes it on. |
| A report | The hub asks the match for what that player wrote. |
| The end | The players see the result from the match. The hub gets it, counts coins, prizes, wins, league and history once, and can start the rematch. |
| A match that vanished without a result | The hub asks after 10 minutes. If it no longer exists, entries go back and everyone is free. |

**Stays on the hub:** cups, because people watch them and the next round waits for them; matches with a player whose app is older. The way a result is counted is the same for both, so cups can follow later.

**Not changed:** searching for a match, who is online, friends and accounts are still one queue in the hub. Whether that must be split is for the load tests to show (phase 6).

Code: `server/src/own_matches.js` (the hub's side), `server/src/match_room.js` (a match), `server/cloudflare/worker.js` (`LiveMatch`), `server/src/match_host.js` (the same in the Node server), `scripts/net/match_link.gd` and `online_service.gd` (the app).

**Turning it on:** first get the new app to players. Then 5% for a few days, and compare `roll_response` with `own_roll_response` in `/health`; then 25%, then 100%. `own_matches` there says how many are being played.

**Checked:** whole matches with the app's own client, two to four players, bots, teams, Snakes & Ladders, a dropped connection of either kind; old app with the new server and new app with the old one; on Cloudflare's runtime on a test machine, the server was killed in the middle of a match and it went on at the same step, with one result counted. **Not checked yet:** real phones, and real players on the live server.
