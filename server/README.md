# RsLUDO Online Server (MVP)

This is the first real backend for **Classic Ludo online rooms**. It is deliberately separate from the offline game and uses server-generated dice and server-validated pawn moves.

## Run locally

Requires Node.js 20+.

```sh
cd server
npm install
npm test
npm start
```

The WebSocket endpoint is `ws://localhost:8787`. The live server is `wss://rsludo-online.xtremrakib.workers.dev` (Cloudflare, below), and that address is built into the app through `rsludo/online/server_url` in `project.godot`. To use another server, set the repository variable `RSLUDO_SERVER_URL` (GitHub: Settings → Secrets and variables → Actions → Variables) to e.g. `wss://ludo.example.com`; the web, APK and Play builds then connect without players typing it. The web version served over HTTPS can only use a `wss://` address. Set `PORT` and `RSLUDO_DATA_DIR` to configure the listener and durable JSON storage directory. Put the service behind HTTPS/WSS at deployment; never expose a plain WebSocket endpoint on the public internet.

## Docker

```sh
docker build -t rsludo-online .
docker run --restart unless-stopped -p 8787:8787 -v rsludo-data:/data -e RSLUDO_DATA_DIR=/data rsludo-online
```

Use a persistent volume. Back up the data directory. For multi-instance production, replace the MVP JSON store and in-memory room registry with a transactional database and shared realtime pub/sub before scaling horizontally.

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `PORT` | `8787` | Listener port |
| `RSLUDO_DATA_DIR` | `server/data` | Durable JSON storage: accounts, sessions, match history, tournaments, rooms and matches in progress, players' cloud saves. Must be on a persistent disk (a Docker volume or your host's persistent disk), or everything is lost on redeploy |
| `RSLUDO_ROLL_SECONDS` | `10` | Time to roll; when it runs out the server rolls for the player |
| `RSLUDO_MOVE_SECONDS` | `15` | Time to pick a pawn after rolling; when it runs out the server moves one |
| `RSLUDO_BOT_SECONDS` | `20` | How long a quick match waits for people before bots take its empty seats; `0` turns bots off |
| `RSLUDO_CLOUDFLARE_PLAN` | empty | `free`: warn before the daily limits of Cloudflare's free plan. `paid`: do not |
| `RSLUDO_MATCH_ROOMS` | empty | Only for tests: this share (0-100) of the new matches on their own, whatever the admin set |
| `RSLUDO_COIN_ENTRIES` | `100,500,1000` | Entries for coin tables; an empty value turns them off, and apps then hide the choice |
| `RSLUDO_AUTO_TOURNAMENTS` | on | Keep an open 4-player "Quick Cup" that starts when full (`0` to disable) |
| `RSLUDO_ADMIN_KEY` | unset | Enables the admin API (at least 16 characters). Keep it secret |
| `RSLUDO_ADMIN_EMAILS` | unset | Who may set up cups from the app's Admin screen: Google sign-in emails, comma-separated. Only accounts signed in with Google count (an email typed with a password is never trusted for this). On Cloudflare the deploy workflow passes the `RSLUDO_ADMIN_EMAILS` repository variable |
| `RSLUDO_ADMIN_ACCOUNTS` | unset | Same, by account id, comma-separated |
| `RSLUDO_CHECKIN_MINUTES` | `5` | Cup matches: minutes both players get to press READY once their round opens. Whoever has not, loses by walkover |
| `RSLUDO_PUBLIC_URL` | unset | Public HTTPS address of this server, e.g. `https://ludo.example.com`. Required for Google/Firebase sign-in |
| `RSLUDO_SIGN_IN_PROVIDERS` | `google` | Sign-in buttons to show, comma-separated: `google`, `facebook`, `microsoft`, `phone`. Each must also be enabled in Firebase |
| `FIREBASE_WEB_CONFIG` | unset | Firebase web config as JSON. Overrides `firebase-web-config.json` |

## Cloudflare Workers

`cloudflare/` runs the same server on Cloudflare: one Durable Object (`GameHub`) holds every player, room, account and tournament (and one `LiveMatch` each the matches the admin chose to play on their own, [docs/MATCH_ROOMS.md](../docs/MATCH_ROOMS.md)), and keeps them in its SQLite storage, so redeploys and restarts keep accounts, cloud saves and matches in progress. Passwords use PBKDF2 there (scrypt is too slow for Workers); old scrypt hashes still verify.

```sh
cd server/cloudflare
npm install
npx wrangler dev          # local test on http://localhost:8787
npx wrangler login        # once
npx wrangler deploy       # prints https://rsludo-online.<your-subdomain>.workers.dev
```

The live deployment is `https://rsludo-online.xtremrakib.workers.dev`. **Automatic deploys:** `.github/workflows/deploy-server.yml` runs `wrangler deploy` whenever server code reaches `main` (and from the Actions tab with **Run workflow**). It needs the repository secret `CLOUDFLARE_API_TOKEN`, made in Cloudflare (My Profile → API Tokens) from the **Edit Cloudflare Workers** template; add `CLOUDFLARE_ACCOUNT_ID` too only if the token can reach more than one Cloudflare account. Without the token the workflow skips the deploy with a notice. After a deploy, `/health` reports the commit in `build`.

Then point the app at `wss://rsludo-online.<your-subdomain>.workers.dev` (the `RSLUDO_SERVER_URL` repository variable, or `rsludo/online/server_url` in `project.godot`) and add `rsludo-online.<your-subdomain>.workers.dev` to Firebase Authentication → Settings → Authorized domains. Optional settings: `RSLUDO_ADMIN_KEY` (`npx wrangler secret put RSLUDO_ADMIN_KEY`), `RSLUDO_PUBLIC_URL`, `RSLUDO_ROLL_SECONDS`, `RSLUDO_MOVE_SECONDS`, `RSLUDO_BOT_SECONDS`, `RSLUDO_SIGN_IN_PROVIDERS`, `FIREBASE_WEB_CONFIG`.

## Code layout

- `src/rules.js` — authoritative Classic Ludo rules (dice outcome, legal moves, captures, forfeits, ranking).
- `src/firebase.js` — Firebase Authentication: verifies Firebase ID tokens (signature with Google's published keys, project, issuer, expiry).
- `src/pages/sign_in.html` — the browser sign-in page (Firebase web SDK).
- `firebase-web-config.json` — the Firebase web app config (public values, safe to commit).
- `src/accounts.js` — email/password accounts (scrypt hashes) and sign-in sessions (only SHA-256 token hashes stored). Accounts are read when needed and let go of after a minute or two: save an account before the next `await`, and `get()` it again afterwards. `src/account_index.js` finds them by email, sign-in, phone or friend, and ranks them.
- `src/tournaments.js` — single-elimination bracket logic (random seeding, byes, advancement).
- `src/chat.js` — in-match text chat (filtered), emoji reactions and voice chat relay.
- `src/game_server.js` — sessions, presence, rooms, matches, turn timers, tournament orchestration.
- `src/index.js` — HTTP + WebSocket wiring, `/health` and the admin API.

## Protocol v2

Connect by WebSocket. First message:

```json
{"type":"HELLO","display_name":"Guest","reconnect_token":"<optional>","session_token":"<optional>"}
```

The server replies `WELCOME` with the player ID, a reconnect token and, when the session token is valid, the signed-in `account`. Keep both tokens private.

**Account:** `REGISTER {email,password,display_name}`, `LOGIN {email,password}` → `AUTH_OK {session_token, account}`; `LOGOUT {session_token}`, `CHANGE_PASSWORD {old_password,new_password}` (signs out other devices), `DELETE_ACCOUNT {password}` → `ACCOUNT_DELETED` (accounts with Google linked confirm with `SOCIAL_SIGN_IN_START {delete:true}` instead, so the page can also remove the Firebase user; refused with `DELETE_IN_MATCH` during a match), `UPDATE_PROFILE {display_name}`, `ACCOUNT`, `MY_HISTORY`, `LEADERBOARD`. Registering from a guest session adds that guest's earlier online results to the new account. Signing in on a second device moves the session there (`SESSION_REPLACED` is sent to the old one).

**Google and other providers (Firebase):** `SOCIAL_SIGN_IN_START {link}` → `SOCIAL_SIGN_IN_URL {url, state, poll_secret, providers}`. The app opens `url` (this server's `/auth/start` page) in the system browser. The page signs in with Firebase and posts the Firebase ID token to `/auth/complete`; the server verifies it and the waiting app receives `AUTH_OK` (or `SOCIAL_LINKED` when linking). If the app was in the background, it sends `SOCIAL_SIGN_IN_POLL {state, poll_secret}` to collect the result. `UNLINK_SOCIAL` removes the link from an account that also has an email and password. `WELCOME.social_sign_in` lists the offered providers.

**Players online:** `ONLINE_PLAYERS` → `PRESENCE {online_count, players}` (also pushed on changes); `INVITE_PLAYER {player_id}` sends the target an `INVITE` with the room code; `DECLINE_INVITE`.

**Rooms and matches:** `CREATE_ROOM`, `JOIN_ROOM`, `QUICK_MATCH` (starts automatically when full), `SET_READY`, `START_MATCH`, `ROLL_REQUEST`, `MOVE_REQUEST`, `RESYNC_REQUEST`, `LEAVE_ROOM` / `FORFEIT` (leaving a running match forfeits the seat), `REMATCH` (reopens a finished casual room).

**Rolls and moves:** each carries an `action_id` (16 to 64 hex digits or dashes, new for every tap). The `MATCH_EVENT` or `ERROR` that answers it carries the same `action_id`. Sent again with the same id, it gets its first answer with `duplicate: true`, even when the turn has passed; nothing is played twice. A repeat should also carry `sequence`, the match's sequence when the player tapped: if the server never saw the action and the match has moved on, it answers `STALE_ACTION`. `ROLL_REQUEST` may carry `last_ms`, how long the previous roll took from tap to answer. `/health` shows these times in `roll_response` for this hour and the last one (counts only, "at most" values; apps measure them, so a modified app could send wrong ones). The app's side is described in `docs/ONLINE_SCALE_AUDIT.md`.

**Quick mode:** `CREATE_ROOM` and `QUICK_MATCH` with `quick_game: true` (not with `team`) play a shorter match: each player races 2 pawns that start on their start square (pawns 3 and 4 sit out, stored as already home, progress 56), and the match ends as soon as one player brings both home; the others are placed by how far they got. A captured pawn goes back to base and needs a 6 as usual. Quick searches only match other Quick players. Room snapshots carry `quick_game`, match states carry `quick_game` and `pawns_in_play: 2`, and `PRESENCE.modes` counts `quick` beside `classic` and `team_up`.

**Coin tables:** `QUICK_MATCH {entry}` searches among players who picked the same entry (any game; not Team Up, friends' rooms or rematches, which are free). It needs an account. Everyone's entry is paid when the match starts, never while searching. The winner takes the pot; with 3 or more players second place gets its entry back. Leaving loses the entry. Bots that fill a table pay and win like anyone else. `WELCOME.coin_entries` lists the entries, and room snapshots carry `entry` and `prizes`. Entries and prizes wait in the account (`account.coin_moves`, each with an id) until the app has booked them and sends `COIN_MOVES_DONE {ids}`, so a lost connection never loses or doubles coins; the next coin table opens only once they are booked. The balance itself is kept by the app, so the server cannot tell whether a modified app really had the coins. That is why entries and prizes never count on the leaderboard. Coins cannot be bought or cashed out.

**Tokens:** `SET_LOOK {look}` tells the server how a player's pawns look (a short name such as `king`; the apps draw the names they know and show Classic for others). Every player in a room snapshot carries `look`. It is only a look: it never changes the rules, and the coins that unlock it are kept by the app like the dice styles.

**1 Kill Win:** `CREATE_ROOM` and `QUICK_MATCH` with `kill_game: true` (not with `team` or `quick_game`): each player starts with one pawn on its start square and three in base, and the first capture wins the match at once. A player who brings all four pawns home without a capture wins too. The others are placed by how far they got. Searches only match other 1 Kill Win players. Room snapshots and match states carry `kill_game`, and `PRESENCE.modes` counts it as `kill`.

**Snakes & Ladders:** `CREATE_ROOM` and `QUICK_MATCH` with `snakes_game: true` (2 to 4 players): one pawn each, first to land exactly on 100 wins, and with 3 or 4 players the rest play on for the places. The server picks one of the five boards for each match. There is only `ROLL_REQUEST`; the roll moves the pawn at once (`PAWN_MOVED`, then `LADDER_CLIMB` or `SNAKE_SLIDE`). Match states carry `snakes_game`, `board {id, title, ladders, snakes}` and `positions` (seat to square, 0 is START). Only apps that send `snakes_ladders: true` in `HELLO` can join; others get `UPDATE_NEEDED`. `PRESENCE.modes` counts it as `snakes_ladders`.

**Team Up with a friend (2 vs 2):** `CREATE_PARTY` makes a private Team Up party; the friend joins with `JOIN_ROOM` and its code (or an `INVITE`, which carries `party: true`) and sits opposite on the same team. `PARTY_SEARCH` (either partner, both connected) searches for two opponents: the pair joins a Team Up search that still has a whole team free, or opens its own that random `QUICK_MATCH` players (or another pair) fill. Partners always share a team. `PARTY_CANCEL` stops the search and both wait together again (`PARTY_UPDATE` reason `SEARCH_STOPPED`). If one partner leaves or stays offline past the search grace, the other stops searching and waits for a new partner (`PARTY_UPDATE` reason `PARTNER_LEFT`). Room snapshots carry `party_lobby` and each player's `party` flag.

**Cloud save (signed-in players):** `CLOUD_LOAD` → `CLOUD_DATA {save}`; `CLOUD_SAVE {save:{match?, profile?}}` → `CLOUD_SAVED`. `match` is the player's unfinished offline match and `profile` their offline stats and history, each with the app's `saved_at` time; a slot set to `null` is cleared. At most 12 KB per account. The app uploads after each turn (at most every few seconds) and keeps whichever copy is newer, so a game started on one phone can be continued on another.

**Friends:** a player is named by `player_id` (someone online) or `account_id` (someone from your own lists or a recent opponent). `FRIENDS` → `FRIENDS {signed_in, friends:[{account_id, display_name, status, player_id, wins}], requests, recent, blocked}` (also pushed when your lists change; `status` is `offline`, `online`, `in_room`, `playing` or `in_tournament`). `FRIEND_REQUEST` → `FRIEND_REQUEST_SENT`, and the other player gets `FRIEND_REQUESTED`; asking someone who already asked you makes you friends at once. `FRIEND_ACCEPT` → `FRIEND_ADDED` to both; `FRIEND_DECLINE` (quiet); `FRIEND_REMOVE`. Friends need accounts on both sides (`FRIENDS_NEED_ACCOUNT`, `PLAYER_IS_GUEST`).

**Blocking and reports (guests too):** `BLOCK_PLAYER` → `PLAYER_BLOCKED`: no chat, reactions, voice, invites, friend requests or random matches between the two; the blocked player is not told (their invites and requests look sent). A guest's blocks last as long as their session. `UNBLOCK_PLAYER`. `REPORT_PLAYER {reason, note}` (`chat voice name cheating other`) → `REPORT_SENT`; the server keeps it for 90 days with up to 10 of the reported player's latest messages in that room, and tells admins online (`REPORT_RECEIVED`). Admins: `ADMIN_REPORTS` → `ADMIN_REPORTS {open_count, reports}`; `ADMIN_REPORT_ACTION {report_id, action}` with `dismiss`, `mute_1`, `mute_7`, `mute_30` (days without chat, reactions and microphone: `CHAT_MUTED`), `unmute` or `reset_name`.

**Chat and voice (players in the same room):** `CHAT_SEND {text}` → everyone in the room gets `CHAT {message:{id, player_id, seat, display_name, text, at}}`. Text is cut to 120 characters; control characters and links are removed and common swear words are replaced by asterisks; at most 6 messages per 15 seconds (`CHAT_TOO_FAST`). `EMOTE {emote}` (one of `laugh love wow cry angry cool heart fire star thumbs_up`) → `EMOTE {player_id, seat, emote}`. `CHAT_HISTORY` → `CHAT_HISTORY {messages, voice:{piece_ms}}` (the room's last 30 messages and the shortest voice piece the server takes) and the room's `VOICE_STATE`. `VOICE_STATE {listening, mic}` → `VOICE_STATE {players:[{player_id, seat, listening, mic}]}` to the room. `VOICE_DATA {seq, data}` carries `piece_ms` (80 ms; a quarter second when the server does not say) of 16 kHz IMA ADPCM audio in base64 (the app sends it only while the player talks); it is relayed to room members who are listening, never stored, and limited per player (excess frames are dropped). Muting is done in the app. Chat history is kept in memory only.

**Tournaments:** `TOURNAMENT_LIST` → `TOURNAMENT_LIST {tournaments, live, is_admin}` (`live` lists the cup matches being played, with their `room_id`, players and viewer count). `TOURNAMENT_DETAIL {tournament_id}` → `TOURNAMENT_UPDATE` (the bracket, round times, each match's check-in, walkovers and `room_id` while playing, the cup's points table, and the asker's `my_match`); after it, updates to that cup reach the asker too. `TOURNAMENT_REGISTER` (joins, or sends a join request to the admin) and `TOURNAMENT_WITHDRAW` (only before the cup starts; also takes back a waiting request). When a player's match opens they get `TOURNAMENT_CALL {tournament_id, opponent_name, checkin_deadline, checkin_ms_left}`; `TOURNAMENT_READY {tournament_id}` checks them in, and the match starts as soon as both are ready. A ready or playing player cannot join casual rooms (`IN_TOURNAMENT`); before that, casual play is fine. `TOURNAMENT_POINTS` → the cup points table. `ACCOUNT` carries `cup_points`, `is_admin` and `cup_prizes_waiting` (coin prizes not yet added to the app's coins); `CLAIM_CUP_PRIZES` → `CUP_PRIZES {prizes, coins}` hands them over once.

**Messages with the admin:** a player who asked to join a cup or plays in it can message the admin about it, and the admin can message each such player: `CUP_MESSAGE_SEND {tournament_id, text, account_id?}` (`account_id` only for the admin, naming the player) → `CUP_MESSAGE` to the player and the admins online. `CUP_MESSAGES {tournament_id, account_id?}` → `CUP_MESSAGES {messages}` and marks them read. Unread counts are in cup summaries (`unread_messages`) and on the Admin screen (per request and player). Text is cleaned like match chat (no links, blocked words starred, 120 characters) and limited to 12 messages a minute. Players cannot message each other here.

**Watching cup matches live:** anyone, guests included, sends `SPECTATE {room_id}` for a cup match being played → `SPECTATING {room}`, then gets the same `MATCH_EVENT`, `ROOM_SNAPSHOT` and `MATCH_COMPLETED` messages as the players, marked `spectator: true`. Watchers cannot roll, move, chat or talk. `RESYNC_REQUEST` works for them too; `STOP_SPECTATING` ends it, and joining any room stops it. Room snapshots carry `viewers`, the number of people watching. Casual matches cannot be watched.

**Admin (accounts named in `RSLUDO_ADMIN_EMAILS` / `RSLUDO_ADMIN_ACCOUNTS`):** `ADMIN_CREATE_TOURNAMENT {name, capacity, starts_at, round_times, prize_coins:{champion, runner_up, semi_finalist}}` → `ADMIN_TOURNAMENT_CREATED`; `ADMIN_TOURNAMENTS` (cups with their join requests); `ADMIN_APPROVE_REQUEST` / `ADMIN_DECLINE_REQUEST {tournament_id, account_id}`; `ADMIN_START_TOURNAMENT {tournament_id}` (start now) and `ADMIN_CANCEL_TOURNAMENT {tournament_id}` → `ADMIN_DONE`. Others get `ADMIN_ONLY`.

**Weekly league (`src/league.js`):** `LEAGUE` → `LEAGUE {week, ends_in_s, signed_in, tier, leagues, up, down, down_from, min_points, entries:[{place, display_name, points, me}]}`. Signed-in players join a group of up to 20 in their league (Bronze, Silver, Gold, Diamond) with their first quick or cup match of the week; points are the coins won in those matches, and rooms with friends do not count. On Monday 00:00 UTC the first three get coins (as `coin_moves`), the first five move up and, in groups of 10 or more, the last three move down. A prize or a move up needs 100 points. `ACCOUNT` carries `league_tier` and, until the app sends `LEAGUE_SEEN`, `league_result`. Stored in `league.json`.

**Live settings (`src/live_settings.js`):** what the admin changes for every player without an app update. `ADMIN_LIVE_SETTINGS {changes?}` (admin only) → `LIVE_SETTINGS {settings, coin_entries, saved}`, sent to everyone connected after a change. `changes` holds any of: `message {title, text, days}`, `extra_coins {factor 2-3, days}`, `event {week, event:{title, stat, target, coins}}`, `daily` (seven amounts), `mission_factor` (1-3), `off` (any of `voice chat coin_tables cups snakes_online six_players league`), `newest_build` and `match_rooms` (0-100: how many of 100 new matches are played on their own); `null` for `message`, `extra_coins`, the week's `event` or `daily` puts the app's own back. One invalid value (`INVALID_SETTING`) changes nothing. Extra coins count for online matches on the server, so also on the leaderboard; cup prizes and coin tables stay as they are. Requests for a feature that is off get `FEATURE_OFF`; matches being played go on. `WELCOME` carries `live_settings`, and apps that are not connected read `GET /settings` (public). The last 100 changes are stored with who made them.

The client never supplies a dice result, destination, capture list, ranking or winner.

## Google sign-in setup (Firebase Authentication)

The server ships with the Firebase web config for project `report-95401783` in `firebase-web-config.json`. These values are public identifiers, not secrets; Firebase is protected by its authorized domains and security rules. No client secret is needed on this server.

1. Firebase console → **Authentication → Sign-in method**: enable **Google** (and any of Facebook, Microsoft, Phone you want).
2. Firebase console → **Authentication → Settings → Authorized domains**: add the game server's domain (the host of `RSLUDO_PUBLIC_URL`).
3. Set `RSLUDO_PUBLIC_URL` on the server (and `RSLUDO_SIGN_IN_PROVIDERS` if you enabled more than Google), then restart. The log says "Google/Firebase sign-in disabled" while it is missing.
4. Facebook and Microsoft also need their app ID and secret entered in the Firebase console (not on this server). Phone sign-in needs the server's domain authorized for reCAPTCHA (step 2 covers it).

How it works: the game opens this server's sign-in page in the system browser (works on Android, desktop and web without a native plugin). The page uses the Firebase web SDK with in-memory persistence (no Firebase session is kept in the browser) and posts the Firebase ID token back. The server verifies the token's signature against Google's published keys and checks project, issuer and expiry before trusting it. Only the game that started the sign-in can collect the result (one-time state plus a poll secret that never appears in the browser).

Account rules:
- A Firebase user seen before signs in to its account.
- A new Firebase user creates an account. Only a verified email is stored; phone-only users have no email.
- If the verified email already belongs to an email/password account, the server refuses instead of merging. The player signs in with their password and taps **Link** on the Account screen.
- Accounts created this way can add a password later (if they have an email); unlinking requires one.

## Match policies

- **Turn timers (no pausing):** online matches cannot be paused. Each player has `RSLUDO_ROLL_SECONDS` (default 10) to roll and then `RSLUDO_MOVE_SECONDS` (default 15) to pick a pawn. The countdown starts once the apps have had time to show the last action (dice, hops, captures). When a timer runs out the server rolls, or moves a pawn: a capture first, then bringing a pawn home, then bringing a pawn out of base, then landing on a safe square or in the home column, otherwise the most advanced pawn. Those messages carry `auto: true`, `auto_seat` and `auto_step` (`roll` or `move`). Snapshots carry `turn_ms_left` (including the animation allowance) and `turn_timeout_ms` (the full time for the current step); apps show `min(turn_ms_left, turn_timeout_ms)`. A player who misses more than 5 rolls in a row forfeits. Disconnecting does not stop the clock either.
- **Bots fill empty quick-match seats:** when a quick match (Classic or Team Up, including a Team Up pair searching together) still has empty seats `RSLUDO_BOT_SECONDS` (default 20) after the search started, bots take them and the match starts. A search waits while any of its players is offline (within their 20-second grace). Bots are named like `Mina (Bot)`, carry `bot: true` in room snapshots and results, are never counted as online players, and never join friends' rooms, Team Up parties or tournaments. A bot waits for the apps to show the last action, pauses 0.6 to 1.4 seconds, then rolls or moves (the pawn is chosen by `src/bot.js`, which weighs the position each move leaves: captures, dangers, safe squares, pairs and the next roll; the dice are the same as for people), so its timer never runs out. Once only bots are still racing (every person finished or left), the match ends with the places as they stand. Matches with bots count as games played but not as wins, so bots cannot be farmed for the leaderboard. Rooms snapshots of quick searches carry `bot_fill_ms` and `bot_fill_ms_left`.
- **Disconnects (rejoin):** a player who loses their connection keeps their seat for 90 seconds (`rejoin_grace_ms` in `WELCOME` and snapshots) and rejoins the same match by reconnecting with their reconnect or session token; after that the seat is forfeited so the match can finish. While they are offline their turns play automatically after 3 seconds instead of the full timer, and those turns never count toward the idle forfeit. Back on their own turn, they get the full timer again. Snapshots mark them `connected: false` with `away_ms_left`, the time left to come back. An app that has sent `PING` keep-alives and then stays silent for 40 seconds is treated as disconnected, since phones often lose the network without closing the socket.
- **Forfeits:** a forfeited player ranks below everyone still racing. When only one player remains, they win.
- **Accounts, sign-ins, cloud saves and history** are records of their own too (`src/records.js`: the folders `live-account`, `live-sign_in`, `live-cloud` and `live-result`, or rows). `live-by` and `live-rank` are made from the accounts to find and rank them. `match-history.json` is a copy of the history in one piece, renewed once a day and at once when an account is deleted.
- **Health (`src/monitor.js`):** counts per quarter of an hour, kept for a week in the document `monitor`, and the alerts that follow from them. `GET /health` shows the alerts to anyone; `ADMIN_HEALTH` (admin only) → `ADMIN_HEALTH {alerts, recent, hours, week, builds, today}`. What each alert means: [docs/RUNBOOK.md](../docs/RUNBOOK.md). A mistake in the code is logged as one JSON line (`event: "error"`) and answered with `REQUEST_FAILED`.
- **Matches on their own:** an app that says `match_rooms: true` in `HELLO` may get `own {match_id, ticket}` with `MATCH_STARTED` or `RESYNC`. It then opens a second WebSocket to `/match/<match_id>`, sends `HELLO {reconnect_token: ticket}` and plays there; see [docs/MATCH_ROOMS.md](../docs/MATCH_ROOMS.md).
- **Restarts and redeploys:** open rooms, matches in progress (board, turn and players) and guest identities are kept one by one (`src/live_saver.js`: the folders `live-room` and `live-session`, or rows in SQLite on Cloudflare). Every roll and move is saved before the players see it, everything else within a second or so, so a server that is killed without warning goes on from the step the players saw. After a restart the apps reconnect by themselves and the match carries on; each player gets a fresh turn timer and the full 90-second reconnect grace.

## Tournaments

Single-elimination cups for 2-player Classic Ludo, with 4, 8 or 16 places. Seeding is random and recorded; byes go to the first seeds.

- **Set up by the admin:** name, places, coin prizes, when sign-ups close (`starts_at`) and the start time of every round (`round_times`, one per round, in order, after sign-ups close). With fewer players than places the bracket is shorter and the last round times are used. At closing time a cup with at least two players starts; otherwise it is cancelled. The free "Quick Cup" has no times: it starts when full and each match opens as soon as both players are known.
- **Join requests:** cups the admin sets up need the admin's approval. `TOURNAMENT_REGISTER` sends a request. The admin sees requests on the Admin screen (`ADMIN_TOURNAMENTS`, pushed to admins online as they come in) and answers with `ADMIN_APPROVE_REQUEST` / `ADMIN_DECLINE_REQUEST {tournament_id, account_id}`. Approving puts the player in the cup; a declined player cannot ask again for that cup. The player gets `TOURNAMENT_REQUEST_ANSWERED {approved}`, and every cup summary carries `needs_approval` and `request_status` (`pending`, `approved`, `declined` or null). `TOURNAMENT_WITHDRAW` takes back a waiting request. The free Quick Cup needs no approval.
- **Playing on time:** at a round's time each of its matches opens and both players are called. They have `RSLUDO_CHECKIN_MINUTES` (5) to press READY; the match room opens once both are ready. A player who has not pressed READY in time loses by walkover and the other wins and gets the points. If neither came, both are out and their next opponent goes through without playing.
- **Prizes:** in-game coins the admin sets per cup, for the champion, the runner-up and each semi-finalist who lost a played match (nobody gets a prize for a match they did not come to). Prize coins count on the coins leaderboard at once and wait in the account until the app adds them to the player's coins. There is no entry fee in the game.
- **Cup points:** 10 for every match won (walkovers too, not byes), 20 more for each finalist who came, 50 more for the champion. Kept per cup and added up per player (`TOURNAMENT_POINTS`).
- **Watching:** every cup match can be watched live by anyone (see the protocol above).

Results and an audit trail (requests, approvals, check-ins, walkovers, results) are stored in `tournaments.json`; champions and tournament counts appear on the leaderboard. If the server restarts during a tournament, matches in progress continue where they were.

Admin API (requires `Authorization: Bearer $RSLUDO_ADMIN_KEY`):

```sh
curl -X POST https://HOST/admin/tournaments -H "Authorization: Bearer $KEY" -d '{"name":"Weekend Cup","capacity":8,"starts_at":"2026-12-20T12:00:00Z"}'
curl https://HOST/admin/tournaments -H "Authorization: Bearer $KEY"
curl -X POST https://HOST/admin/tournaments/ID/start -H "Authorization: Bearer $KEY"
curl -X POST https://HOST/admin/tournaments/ID/cancel -H "Authorization: Bearer $KEY" -d '{"reason":"Maintenance"}'
```

## Current limits

- Classic Ludo, 2 to 6 players (3 players sit Red, Green, Yellow). Five and six play on a board with six arms: 78 track squares instead of 52, home at step 82 instead of 56, seats 4 (Orange) and 5 (Purple). The number of seats decides the board. An app says it can show that board with `six_arms: true` in `HELLO`; others get `UPDATE_NEEDED` when they try to join such a room. Tournaments use 2-player matches.
- Sign-in is email and password, or Firebase Authentication (Google by default; Facebook, Microsoft and phone once enabled). Password reset by email needs an email-sending provider and is not included yet.
- One server process with JSON storage (rooms and matches survive restarts). Use a transactional database and shared pub/sub before running several instances.
- Cup prizes are in-game coins only, and there is no entry fee in the game. Chat and voice are for players in the same room only; there is no reporting or blocking across matches yet.

Do not take real money for tournaments until the separate legal, store-policy, payment-provider and admin approval gates in `docs/ONLINE_TOURNAMENT_PRD.md` are met.

## Security notes

- WebSocket requests are rate-limited by remote IP and message type; sign-in attempts are also limited per email.
- Passwords are hashed with scrypt; sign-in failures return one generic message.
- Display names are stripped of control characters and capped at 18 characters. Public lists never include emails.
- Serve behind HTTPS/WSS. Back up the data directory.
