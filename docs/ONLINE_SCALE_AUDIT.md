# Online play: speed, reliability and scale

What the PRD "Complete Online Multiplayer Responsiveness, Reliability & Scalability" v2.0 asks for, what the code did when it was checked (31 December 2026), what has changed, and what is next.

**No number of concurrent players has been proven for the live service yet.** What was measured in phase 6, and what is missing: [CAPACITY.md](CAPACITY.md). The measurements below are of the code on one test machine. They show where it gets slow; they are not a capacity.

## Why the dice felt slow

| Part | Finding |
| --- | --- |
| App | **The cause.** The dice did not move, and made no sound, until the server's answer came back. |
| Network | The whole round trip was visible. With 800 ms added, the dice moved 814 ms after the tap. |
| Server | Handling a roll takes about 0.1 ms, also with 5,000 players in memory. |
| Queue | Everything shares one queue. Once a second it also saved all matches, which held up rolls (much less since phase 2). |

Measured with the real game screen and a real local server, 400 ms added each way: tap to moving dice was 814 to 815 ms before and 6 to 7 ms now. The drawing time of a phone comes on top; this has not been measured on a real phone.

## What changed (PRD phase 1: PR-A and PR-B)

```
tap ──> waiting ──> answered: lands on the server's number
          │
          ├─ refused ............ dice put down, short message; if the timer was faster, catch up
          ├─ 1.5 s .............. "Slow connection. Waiting for the server..."
          ├─ 3 s and 6 s ........ the same action again (same action_id)
          ├─ 9 s ................ ask for the match's state, then a new tap is possible
          └─ connection lost .... dice put down; once back, the same action again,
                                  but only if the match still waits for that step
no connection at the tap ──> "Your tap was not sent"; nothing is sent later
```

- The dice tumbles from the tap and never shows a number of its own. The same tumble goes on into the landing.
- One roll or move at a time. More taps send nothing.
- The server used to answer a repeated roll with "not your turn" if that roll had ended the turn. It now gives the first answer again.
- After a server restart the match may go on from a save up to a second old. The app used to ignore the steps it thought it had already seen; it now follows the server.
- Old apps work with the new server, and new apps with the old one.

**Rollback:** switch off "Dice rolls at once when tapped" in the admin's live settings. The dice then moves when the answer comes, as before. The retries stay on.

## Phase 2: restarts and lost connections (PR-C)

Cloudflare restarts a server without telling it first ([no shutdown hooks](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/)), for example a few minutes after each deploy. So nothing can be announced or saved at that moment. Instead:

- **Every roll and move is saved before the players see it**, one small row for that match. Before, everything was saved once a second, and a restart could take back a roll.
- A finished match, its coins and its place in the history are saved in the same step, so it is never paid twice.
- Rooms and sessions are separate items (`server/src/live_saver.js`). Only what changed is written; a slow round over all of them catches anything missed.
- The app says "The server was restarted. Your match goes on."
- Phones come back at slightly different moments, not all at once, and many phones behind one mobile network address are let in together.
- A connection the server never greets is tried again after 25 seconds. The app used to wait forever.
- Someone who comes back too late, or was signed out, is told so and led on. They used to be left on a dead board.
- One room can send at most 300 messages in 10 seconds. Rolls, moves, leaving, recovery and voice (limited per player) do not count.
- `/health` counts players who came back to their match (`rejoins`).

Tested by killing the server without warning: 4 times with the live server's own code (`wrangler dev`), and it went on from exactly the step the players had seen each time; a match saved by the version before was taken over; the real app was connected again after 1.1 to 1.4 s (target 5 s), and a roll cut off by the kill was played once. These were local; a real restart also has the time Cloudflare and the phone's network take.

**Rollback:** the version before keeps rooms in another place. Going back to it ends the matches being played and signs guests out of theirs; accounts, coins, friends and history are not affected. Going forward again is safe.

### Rollback

Since accounts are read only when needed (January 2027), a server of pull requests 105 to 110 can take over at any time: it reads the same records and loses nothing. Going forward again, the first start notices that an older server ran and brings the index of accounts up to date; [with many accounts that takes long](CAPACITY.md#accounts).

A server from before pull request 105 finds no accounts at all, and the "Deploy online server" workflow refuses it. Should one run anyway, going forward again brings everybody back, together with whoever signed up meanwhile. To stop only the separate matches, set them to OFF; no older server is needed.

## PRD requirements

| | Requirement | State |
| --- | --- | --- |
| FR-001 to 008 | Instant feedback, server's dice, one roll, ids, matching answers, send failure, timeout | Done |
| FR-009, 010 | Turn and move checks on the server | Already there |
| FR-011, 012 | Order and recovery | Done: every event has a sequence and the full match state, so a missed one heals with the next. After reconnecting the server sends the state by itself, also after a restart |
| FR-013 | A separate place for each match | Built, switched off: [Matches on their own](MATCH_ROOMS.md). Cups stay in the shared place |
| FR-014 | Room lifecycle | Already there |
| FR-015 | Matchmaking and presence apart from matches | Done for matches on their own: no roll or move passes the hub. Matchmaking and presence themselves are still one queue |
| FR-016, 017 | Presence expiry, safe rejoin | Already there (keep-alives, secret tokens stored as hashes) |
| FR-018 | Rate limits | Done: per address, player, message type and room |
| FR-019 | Cups do not hold up matches | Done for matches on their own; cup matches and the others share the hub's queue |
| FR-020 | Metrics | Done for the server: counts per quarter of an hour, alerts, Admin > SERVER HEALTH, a check from outside, and the [runbook](RUNBOOK.md). Open: see phase 5 below |
| FR-021 | Shutdown | Done, by saving each step before it is shown. Cloudflare gives no warning, so there is no draining |
| FR-022 | Android and web alike | Same code; not yet checked on a real phone |

## Phase 5: alerts and security

| PRD section 12 | State |
| --- | --- |
| Overall health, regions, comparing versions | Admin > SERVER HEALTH, for a week. Regions are the continents Cloudflare sees |
| Alerts: slow rolls, lost connections, queues, errors, saving, resources | `server/src/monitor.js`; sent by `watch-server.yml` through a GitHub issue. The limits are starting values, to be set again with real players |
| Ids to follow one action | `action_id` and `match_id` in the log lines of mistakes. No names, messages, addresses or keys |
| Roles, rollback, telling players, evidence, review | [Runbook](RUNBOOK.md). "Deploy online server" can put an earlier version back |
| **Open** | The phone's own frame rate and the time from tap to first movement are not sent. Separate matches report their rolls without the continent. How long one action takes inside the server cannot be measured on Cloudflare: its clock stands still while the code works. A late clock is used in its place |

| PRD section 10 (security) | State |
| --- | --- |
| Every command checked: who, which room, whose turn | Already there |
| Dice from a secure random source on the server | Already there (`crypto.randomInt`) |
| No action counts twice | Rolls, moves, entries, prizes, results: done |
| Limits on size and number of messages | Done; refused ones are counted, a flood gives an alert |
| Keys only on the server, and what to do when one gets out | GitHub and Cloudflare secrets; steps in the runbook |
| Admin actions kept with who did them | Cups (`audit` of each cup), live settings (the last 100) and answers to reports |
| Nothing private in the logs | Checked by a test for the lines of mistakes |

## What stops growth

All players, matches, voice, cups and accounts go through one Cloudflare Durable Object, `GameHub` "main", which does one thing at a time. Cloudflare documents a [soft limit of 1,000 requests per second per object](https://developers.cloudflare.com/durable-objects/platform/limits/), and says the real rate depends on the work done.

`node server/tools/load.js 100 1000 2000 5000`, all players in matches of four, one core, no network:

| Players | Roll or move, p95 | Every second (timers and saving) | Saved each second | One presence update |
| --- | --- | --- | --- | --- |
| 100 | 0.05 → 0.13 ms | 0.3 → 0.5 ms | 0.05 → 0.01 MB | 1 ms |
| 1,000 | 0.06 → 0.09 ms | 3 → 2 ms | 0.5 → 0.1 MB | 3 ms |
| 2,000 | 0.07 → 0.12 ms | 5 → 5 ms | 1 → 0.2 MB | 5 ms |
| 5,000 | 0.12 → 0.19 ms | 17 → 7 ms | 2.5 → 0.6 MB | 14 ms |

Before → after phase 2. A roll now includes preparing its own save, which is why it takes a little longer; the time to write it is not in these numbers.

Every roll or move also sends about 7 KB in total to the four players, most of it the full room.

1. **Voice comes first.** An open microphone sends a piece every 80 ms, 12.5 a second. If each counts towards the soft limit, about 80 people talking at once reach it, long before the dice do.
2. **Saving.** Matches are saved one by one since phase 2; accounts, sign-ins, cloud saves and history since phase 4. Cups, reports and the league are still whole documents; they are small.
3. **Presence** is worked out for everyone at each update. Since phase 6 less often and in portions when many are online: p95 at 5,000 players went from 168 to 10 to 15 ms.
4. **One queue.** A slow moment anywhere is felt in every match.

## Decision proposed for phases 3 and 4

- **One Durable Object per match**, named by its match id, with its own timer and its own small save. It holds the game rules, chat and voice of that match only.
- **The hub keeps** accounts, sign-in, friends, matchmaking, presence and cups. It gives each player a secret ticket for one seat in one match, and gets the result once at the end, under the match id so it can never be counted twice.
- **The app** opens a second connection to its match with that ticket. Apps without it stay on the hub, so both ways must run side by side until old apps are gone. A match never moves from one way to the other.
- **Costs to check first:** connections that stay open keep an object running, and Cloudflare charges for that time ([pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/)). The prototype uses WebSocket Hibernation and alarms, so a match is only billed while it works.

## The free plan's daily limits

The Cloudflare account looks like it is on the Workers **Free** plan. All its Workers share, per day: 100,000 requests, 13,000 GB-s and 100,000 rows written ([limits](https://developers.cloudflare.com/durable-objects/platform/pricing/)). Past a limit, the online game can fail for everyone until 00:00 UTC. The last week used up to about 9,000 rows and 2,000 GB-s a day.

Every roll and move now writes a row. At an assumed 300 steps a match, about **300 matches a day** would reach the limit. The Paid plan starts at $5 a month and includes 50 million rows. It is needed before opening the game to the public.

## Next steps

1. Phase 4 is built: accounts and history are saved one by one, and [matches on their own](MATCH_ROOMS.md) wait for the admin's switch. Turn it on a little at a time once players have the new app.
2. Phase 6: tested on a computer up to 9,000 players ([results](CAPACITY.md)). The same stages on Cloudflare need Workers Paid. Only what those runs show may be called the capacity.
3. Done: accounts are [loaded only when they are needed](CAPACITY.md#accounts). Next for growth: split the weekly league by group.
