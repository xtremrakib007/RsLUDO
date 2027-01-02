# When something goes wrong

For whoever runs RS Ludo. Each alert links to its chapter below.

**Where you look**

| Place | What it tells |
| --- | --- |
| The app: **Admin > SERVER HEALTH** | What is wrong now, the last day, and this version next to the one before |
| The email or issue "Server alert" on GitHub | Sent by a check from outside about every 15 minutes, so it also works when the server is down. It closes itself when all is well |
| [`/health`](https://rsludo-online.xtremrakib.workers.dev/health) | `"ok":true`, the alerts, and the running version (`build`) |
| Cloudflare > Workers & Pages > **rsludo-online** > Observability | The server's own notes. Search for `"event":"error"` or `"event":"alert"` |
| [cloudflarestatus.com](https://www.cloudflarestatus.com) and [githubstatus.com](https://www.githubstatus.com) | Whether the cause is not ours |

## First five minutes

1. **Is it real?** Open the game and start an online match.
2. **Did something change?** See the last runs of "Deploy online server" under [Actions](https://github.com/xtremrakib007/RsLUDO/actions). If the trouble began with a new version, [go back](#go-back-to-the-version-before) first and look for the cause later.
3. **Is it one part?** Switch that part off: **Admin > LIVE SETTINGS > Switch a feature off** (voice, chat, coin tables, cups, and more). It works within seconds, needs no update, and matches being played go on.
4. **Tell the players** if it lasts longer than about 15 minutes ([how](#tell-the-players)).
5. **Write down** when it began and what you did ([what to keep](#what-to-keep)).

Playing offline, with friends on one phone and against bots always works, also when the server is down.

## Who does what

With one person running the game, that person does all three. With more, agree who does what before they start:

- **Lead**: decides (go back, switch off, wait) and is the only one who changes the live server.
- **Fixer**: looks for the cause and prepares the fix on a branch.
- **Voice**: tells the players, and says when it is over.

## Alerts

The limits are starting values, chosen before there were many players. When an alert comes although all is well, set it again in `server/src/monitor.js` (`RULES`).

### `server_down`

Nobody can play online.

1. Cloudflare's status page: if it is their trouble, tell the players and wait.
2. Cloudflare > Workers & Pages > rsludo-online: an error about **limits** means the free plan's day is used up. The game comes back by itself at 00:00 UTC, or at once after the change to Workers Paid.
3. Began with a new version? [Go back](#go-back-to-the-version-before).
4. Else run Actions > **Deploy online server** > Run workflow (leave the commit empty). It starts the server afresh and keeps accounts and matches.

### `website_down`

1. GitHub's status page: rsludo.com runs on GitHub Pages.
2. Repository > Settings > Pages: the custom domain must say `rsludo.com` without an error.
3. Actions > **Web version** > Run workflow.
4. Has the domain expired? See the company where it was bought.

The Android app does not need the website.

### `daily_limit`

The free Cloudflare plan is nearly used up for today. At 100% the online game stops for everyone until 00:00 UTC.

- **Lasting fix:** Cloudflare > Workers & Pages > Plans > **Workers Paid**. Then set `RSLUDO_CLOUDFLARE_PLAN` to `"paid"` in `server/cloudflare/wrangler.jsonc`, so this alert stops.
- **Until then:** switch voice off (each talking player sends 12 messages a second).
- The numbers are the least that was used: what other Workers in the account and separate matches use is not in them. Cloudflare's own page is exact.

### `slow_rolls`

Players wait too long for the dice. In SERVER HEALTH look at the continents: slow in one only is the network there; slow everywhere is the server.

1. Together with `server_busy`: go on there.
2. Began with a new version: [go back](#go-back-to-the-version-before).
3. One continent far from the server's place: nothing is broken. It is written down for a later decision about servers in more places.

### `slow_rolls_own`

As above, for the separate matches only. Set **Separate matches** to OFF: new matches run on the main server, running ones finish.

### `server_busy`

The main server has more to do than it can.

1. Switch off voice first, then chat.
2. When all players have the new app and separate matches have been fine so far, raise **Separate matches**: those leave the main server alone.
3. Write down players and matches at that moment from SERVER HEALTH: this is the real limit, and phase 6 needs it.

### `many_accounts`

Every account is kept in the main server's memory, and Cloudflare gives it 128 MB. This warning comes at 15,000 accounts; about 20,000 to 25,000 may fill it ([how this was measured](CAPACITY.md#accounts)).

1. Nothing is broken yet. Do not switch anything off.
2. Plan the change that loads accounts only when they are needed, now. It has to be live before 20,000.

### `errors`

Requests fail because of a mistake in the program.

1. Began with a new version: [go back](#go-back-to-the-version-before).
2. Cloudflare > Observability, search `"event":"error"`. `request` says which button, `build` which version, `stack` where in the code. `action_id` and `match_id` tie the lines of one tap and one match together.
3. If it is one feature, switch that off until it is fixed.

A match that keeps failing ends by itself: after half a minute on the main server, after about three minutes as a separate match. Its players get their coins back (a separate match: within ten more minutes). A cup match stays open, so look at the cup in Admin.

### `not_saved`

**The most serious one:** coins, accounts or matches may not be kept.

1. Is the free plan's day used up? See `daily_limit`.
2. Else, or if it comes again: [go back](#go-back-to-the-version-before).
3. Set a message on Home that coins may be late, and do not start a cup.

### `dropouts`

Many players lost their connection during matches. They have 90 seconds to come back, and most do by themselves ("came back" in SERVER HEALTH).

1. Just after a new version went live: everyone reconnects once. Wait 15 minutes.
2. Cloudflare's status page.
3. Compare the continents and the version before.

### `restarts`

The server restarted again and again during matches. Matches go on where they were, but every player sees "reconnecting".

1. Several new versions in a short time cause this too. Wait between them.
2. Otherwise look at `errors`, and for "exceeded" in Cloudflare's Observability (memory or time).

### `unfinished`

More than half of the matches end with someone leaving or dropping out. Often not a fault: one player who leaves many games is enough on a quiet day. With `slow_rolls` or `dropouts`, fix those first. Look at new reports in Admin.

### `flood`

Someone sends far too many messages. They are refused already, and others are not affected.

1. With `server_busy`: Cloudflare > the domain or Worker > Security, and block the address that stands out in the logs there. Many phones in one country can share an address, so block for hours, not for good.
2. Else nothing to do.

### `separate_matches`

Separate matches do not open or disappear. Set **Separate matches** to OFF. When one does not open it is played on the main server; when one disappears, the entries go back to the players by themselves.

## Go back to the version before

1. [The list of changes on main](https://github.com/xtremrakib007/RsLUDO/commits/main): take the last "Merge pull request" from before the trouble and copy its full id (the copy button next to it).
2. Actions > **Deploy online server** > **Run workflow** > paste it under "commit" > Run.
3. Wait until the run is green. It is only green once `/health` shows that version.

Players reconnect for a moment; accounts, coins and matches stay. The next merge to main puts the newest version live again, so merge nothing but the fix.

Versions from before pull request 105 are refused: they save accounts in another way ([details](ONLINE_SCALE_AUDIT.md)).

**The app** cannot go back on phones. On Google Play stop the release (Testing or Production > the release > Halt), switch the broken feature off in Live settings, and send a new version. **The website** goes back by reverting the change on main.

## Tell the players

**Admin > LIVE SETTINGS > Message on Home**, for 1 day. It needs the server; when that is down, the players see "no connection" and can play offline.

- During: "Online matches have a problem. We are fixing it. You can play offline meanwhile."
- After: "Online matches work again. Thank you for waiting!"

Say what does not work and what does. Do not promise a time, and do not name players.

## What to keep

Before it is gone: a screenshot of SERVER HEALTH, the `/health` page, and the log lines from Cloudflare (kept for a few days only). Times in UTC. Do not put names, email addresses or chat in issues: this repository is public.

## Afterwards

Within a few days, as a comment on the alert's issue:

- What did players notice, from when until when, and about how many?
- What was the cause? Why did no test find it?
- What ended it?
- What will be changed so it does not come again, by whom? At least one test.

Nobody is blamed: it is about the cause.

## Accounts and coins

- Every account, save and result is a record of its own. Once a day the server also keeps a copy in one piece, in the same place.
- Cloudflare can put the whole storage back to any moment of the last 30 days ([point in time recovery](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/#pitr-point-in-time-recovery-api)). That takes a small program written for it, and all coins won since then are gone. Only for lost data, never for a single player.
- One player's coins are wrong: see their matches first. Small gifts to everyone are easier through extra coins.

## If a key gets out

Do it at once, without waiting to find out who saw it.

| Key | What to do |
| --- | --- |
| `CLOUDFLARE_API_TOKEN` | Cloudflare > My Profile > API Tokens > **Roll**, then put the new one in the GitHub secret |
| `FIREBASE_SERVICE_ACCOUNT`, `PLAY_SERVICE_ACCOUNT_JSON` | Google Cloud > IAM > Service accounts > Keys: make a new one, replace the GitHub secret, run the workflow, delete the old key |
| The app's signing key | Google Play Console > App integrity > request an upload key reset |
| The admin's Google account | Change its password and sign out everywhere. Remove it from the repository variable `RSLUDO_ADMIN_EMAILS` and run "Deploy online server" until it is safe |

Never paste a key into chat, an issue or the code.

## Once a month

1. Open SERVER HEALTH: has anything grown slowly?
2. Actions > **Watch the live server**: it ran today. GitHub switches it off after 60 days without a change in the repository.
3. Cloudflare's usage and bill.
4. Try [going back](#go-back-to-the-version-before) once on a quiet morning, then run the workflow without a commit.
