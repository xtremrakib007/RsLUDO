# Matches on their own (PRD phase 3, PR-D): prototype

**State: a prototype on a test Worker. The live game does not use it.** The live server still runs everything in one object, `GameHub`.

## The decision

One Durable Object per match, named by its match id. It runs the *same* game server code as today (`server/src/game_server.js`) with a single room in it (`server/src/match_room.js`), so rules, dice, turn order, bots, timers, chat and voice cannot drift apart.

| Question | Answer |
| --- | --- |
| Who owns a match? | The object with that match id, from opening to clean-up. Cloudflare runs [at most one per name](https://developers.cloudflare.com/durable-objects/platform/known-issues/#global-uniqueness), so two copies cannot both save steps. |
| How does a player find it? | The match id is in the address `/match/<id>`. Nothing shared is asked on the way, for the first connection or for coming back. |
| Who gets in? | Only the players it was opened for. The hub makes one random **ticket** per seat and gives the match only its hash. The ticket goes in the first message, never in the address. It opens one seat in one match and ends with it. (The first idea was a signed ticket. This needs no shared secret and is what guests already use to come back.) |
| What does it know? | Its own players' names, looks and blocks, and the settings at the start. No emails, passwords or coins. |
| What does it answer? | Rolls, moves, leaving, recovery, chat, voice, keep-alive. Everything else is refused, `REMATCH` too: new matches come from the hub. |
| What does it save? | Every step, before the players see it, as in phase 2. |
| How does it end? | The result is kept in the match and handed to the hub again and again until the hub has it. The hub files it under the match id, so it counts once. The match empties its storage 10 minutes after the end, but never before the hand-over. |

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

**What this does not show:** how many players the service can carry (phase 6), phones on real networks, or the real app. No app has played on it yet.

## Before live matches can use it (phase 4)

- The hub opens matches this way, takes entries when they start, and turns results into coins, wins, league points and cup rounds in one step.
- The app opens a second connection for the match. Apps without it stay on the hub, so both ways run side by side. A match never changes from one to the other.
- Blocks between signed-in players must be sent along when the match opens; so must a chat pause by the admin.
- Watching cup matches and how many people watch.
- A live setting that sends only some new matches this way, and back again. Matches being played finish where they started.
- Presence: the match tells the hub when it ends, so friends see the right status.
