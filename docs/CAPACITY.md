# How many players can play at once?

PRD phase 6, measured on 2 January 2027. Related: [scale audit](ONLINE_SCALE_AUDIT.md), [matches on their own](MATCH_ROOMS.md), [runbook](RUNBOOK.md).

**There is no proven number for the live service yet.** The tables below come from a test computer. They show what the program can do and where it breaks first. Cloudflare's machines, memory limit and network are different, and the free plan is too small for a real test there.

| Question | Answer today |
| --- | --- |
| Does the program lose, double or mix up rolls in a crowd? | No, in every run up to 9,000 players |
| How many until rolls get slow, on the test computer? | Between 7,000 and 9,000 on one server object |
| How many on Cloudflare? | **Not proven.** Cloudflare's guideline of about 1,000 messages a second for one object would be reached at about 4,000 players, and much sooner with many open microphones |
| How many accounts? | 100,000 fit in memory on a test computer ([how](#accounts)), as the PRD asks. Not measured on Cloudflare |
| How many on the free plan? | It is for testing only ([why](#the-free-plan)) |

## How it was measured

`server/tools/rush.js` starts the live server's own code in Cloudflare's own runtime (workerd), and made-up players in other programs. Each has a real connection and plays by itself.

- **Mix:** 20 of 100 are in the menus; the others search, play matches of two or four, chat, send emotes, lose their connection, come back, and give up. Cups are not in the mix.
- **Speed:** a tap 0.8 to 3.2 seconds after it is one's turn.
- **Checked all the time, also while players come in:** no step missing, none twice, none taken back, everyone comes back as themselves, every tap is answered within 9 seconds of having a connection, no request refused, nobody cut off, at least 98 of 100 connected. "Problems" counts all of these.
- **Conditions:** one computer (4 cores, Xeon 2.3 GHz) for players and server, no network in between, no phones, no region. "Time" is from sending a tap to its answer. A real player adds their own network on top.
- **Sample:** 6,000 to 21,000 rolls and moves for each row of the results, more for the long run. Steps of 5% in the times.
- The whole service is one object here ("Separate matches" off), as on the live server today.

## Results

| Players | In matches | Rolls and moves a second | Messages in a second | p50 | p95 | p99 | Processor | Problems |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2,500 | 1,975 | 341 | 587 | 1 ms | 2 ms | 11 ms | 24% | 0 |
| 5,000 | 3,929 | 690 | 1,165 | 1 ms | 10 ms | 28 ms | 47% | 0 |
| 7,000 | 5,530 | 960 | 1,626 | 3 ms | 52 ms | 94 ms | 76% | 0 |
| 9,000 | 7,113 | 1,051 | 1,896 | 385 ms | 568 ms | 627 ms | 93% | 0 |

Large crowds differ from run to run. In three runs p95 was 30, 52 and 77 ms at 7,000, and 424, 568 and 1,182 ms at 9,000.

The PRD asks for p95 up to 500 ms and p99 up to 1,000 ms, as the player feels it. At 9,000 the server alone uses all of that or more, and the player's network still comes on top, so 9,000 is too many for one object here. 10,000 and 20,000 were not tried: this computer runs out of open connections, and one object is already full.

**Ten minutes at 1,500 players:** 136,881 rolls and moves, p95 2 ms from start to end, no problems (with an earlier, less strict version of the test). The memory of the whole server process rose all the time, from 450 to 608 MB. The program itself does not keep growing when many matches are played one after the other (finished matches are forgotten after a while), so this looks like the runtime on this computer not giving memory back. That is not proven, and it has to be watched on Cloudflare.

### When something breaks

| What | Result |
| --- | --- |
| 2,500 players, all connections cut at once | 95 of 100 back within 2.0 s, no problems |
| 5,000 players, server killed without warning | Server up after 1.9 s, 95 of 100 back within 4.0 s, no problems. 59 taps were sent again; each counted once |
| 5,000 players, all connections cut at once | 95 of 100 back within 7.5 s (the goal is 5), no roll lost. **But it does not show what the server would do:** this computer ran out of open files, and the runtime crashed and started again in the middle |

Who leaves a match in the last second before the server stops can find themselves back in it and has to leave again: 3 to 9 players of 5,000. Leaving is saved about once a second.

### Voice and separate matches

| 2,500 players | Messages in a second | p50 | p95 | p99 | Processor | Problems |
| --- | --- | --- | --- | --- | --- | --- |
| 5 of 100 players in matches have an open microphone | 1,789 | 1 ms | 2 ms | 12 ms | 29% | 0 |
| Every match in an object of its own | 699 | 1 ms | 8 ms | 18 ms | 38% | 0 |
| The same, after a kill | 801 | 1 ms | 15 ms | 972 ms | 36% | 0 (95 of 100 back within 6.5 s, the goal is 5) |

On this computer all objects share one processor core, so separate matches cannot show their benefit. On Cloudflare they can be spread out.

## What was fixed

**Telling everyone who is online.** Twice a second the server told every player, all in one go, and rolls had to wait. Now it does so less often when there are many (up to every 10 seconds), 200 players at a time, and rolls fit in between. Someone who just came in gets the last known list at once. With 200 players or fewer nothing changes.

| 5,000 players | p50 | p95 | p99 | Messages out a second | Processor |
| --- | --- | --- | --- | --- | --- |
| Before | 3 ms | 168 ms | 185 ms | 9,814 | 70% |
| After | 1 ms | 10 to 15 ms | 20 to 29 ms | 3,400 | 50% |

**Accounts are read only when needed** ([below](#accounts)). The warning [`many_accounts`](RUNBOOK.md#many_accounts) comes at 90,000.

## What limits growth

### Accounts

Cloudflare gives an object [128 MB](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/). Until January 2027 the main server kept every account, sign-in and cloud save in it, and would have been full at 20,000 to 25,000 accounts. Now it reads an account when it is needed and lets go of it one to two minutes after its last use. Small records next to the accounts find them by email, Google sign-in, phone or friend, and hold the numbers of the leaderboards.

Measured on a computer with the live server's store on SQLite (`node --expose-gc server/tools/memory.js 1000 10000 25000 100000`):

| Accounts | Memory before | Now, 3,000 in use and leaderboard open | Start before | Start now | Leaderboard: first time, then |
| --- | --- | --- | --- | --- | --- |
| 1,000 | 5 MB | 3 MB (1,000 in use) | 0.03 s | 0.001 s | 4 ms, 0.1 ms |
| 10,000 | 46 MB | 9 MB | 0.2 s | 0.01 s | 20 ms, 1.4 ms |
| 25,000 | 114 MB | 12 MB | 0.7 s | 0.03 s | 31 ms, 2 ms |
| 100,000 | 456 MB | 23 MB | 3.5 s | 0.1 s | 144 ms, 5 ms |

Finding someone by email took under 1 ms, deleting an account under 10 ms. This is the accounts alone: rooms, connections and the last 5,000 matches come on top, and it was not measured on Cloudflare.

**What is left at this size:**

- The first start after an [older server ran](ONLINE_SCALE_AUDIT.md#rollback) goes through everybody: 0.2 s at 1,000 accounts, 3 s at 10,000, 10 s at 25,000, 47 s at 100,000. Cloudflare may stop a start that long, so with more than about 20,000 accounts going back to a version before this one is no longer safe.
- This week's league is one document, written again after every match. With tens of thousands playing each week it has to be split by group.
- Each match writes one more row for each signed-in player (their place on the leaderboard).

### One object for everything

Cloudflare's guideline is [about 1,000 requests a second for one object](https://developers.cloudflare.com/durable-objects/platform/limits/), less if each is a lot of work. How it counts small messages on an open connection for this is not stated; taken one for one, that is about 4,000 players without voice. Separate matches take rolls, chat and voice out of the main object.

### Memory for connections

The program itself needs about 2 KB for each player online. What Cloudflare counts for each open connection can only be measured there.

### The free plan

[Free](https://developers.cloudflare.com/durable-objects/platform/pricing/): 100,000 saved rows a day for the whole account, the live game included. Every roll and move saves a row. At 1,000 players that is about 135 a second: **the day's rows would be used up in about 12 minutes**, and the online game would stop until 00:00 UTC. Workers Paid starts at $5 a month and includes 50 million rows a month.

## The test on Cloudflare

`server/cloudflare/load_lab` is a test Worker, `rsludo-load-lab`, with the live server's code, its own storage and its own made-up players. It never touches the live server or its data. For the free plan it refuses more than 40 players and stops after 2 minutes. Everything needs a secret key.

```
cd server/cloudflare/load_lab
npx wrangler deploy --secrets-file lab.json   # {"LAB_KEY": "any long random text"}; never commit this file
```

One run on 2 January 2027, 88 seconds, 40 players (29 in matches), players placed in Asia-Pacific, the server's place not recorded, no phones:

| Rolls and moves | p50 | p95 | p99 | Cut and came back | Problems |
| --- | --- | --- | --- | --- | --- |
| 356 | 225 ms | 225 ms | 236 ms | 10 of 11 when it was read (p95 1.4 s) | 0 |

Nearly all of that time is the distance between players and server. This shows that the code works there in the same way. It says nothing about capacity.

## Next

1. **Workers Paid**, then the same stages on Cloudflare: 500, 1,000, 2,500, 5,000, with cuts, and an hour at one level. Raise the two limits in `load_lab/wrangler.jsonc` for it. Only what those runs show may be called the capacity.
2. **Split the weekly league by group**, before tens of thousands play each week.
3. **Separate matches** a little at a time once players have the new app; then 10,000 and 20,000.
4. Cups under load, and real phones on real networks in the regions where players live. Both are not measured.

To repeat the local runs:

```
cd server/cloudflare && npm ci && cd ../..
node server/tools/rush.js --stages 2500,5000 --seconds 15 --settle 8 --rate 300 --spike --kill
```
