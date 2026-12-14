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

The WebSocket endpoint is `ws://localhost:8787`. Set `PORT` and `RSLUDO_DATA_DIR` to configure the listener and durable JSON storage directory. Put the service behind HTTPS/WSS at deployment; never expose a plain WebSocket endpoint on the public internet.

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
| `RSLUDO_DATA_DIR` | `server/data` | Durable JSON storage (accounts, sessions, match history, tournaments) |
| `RSLUDO_TURN_SECONDS` | `30` | Turn timer; an idle player's turn is played automatically |
| `RSLUDO_AUTO_TOURNAMENTS` | on | Keep an open 4-player "Quick Cup" that starts when full (`0` to disable) |
| `RSLUDO_ADMIN_KEY` | unset | Enables the admin API (at least 16 characters). Keep it secret |
| `RSLUDO_PUBLIC_URL` | unset | Public HTTPS address of this server, e.g. `https://ludo.example.com`. Required for Google/Firebase sign-in |
| `RSLUDO_SIGN_IN_PROVIDERS` | `google` | Sign-in buttons to show, comma-separated: `google`, `facebook`, `microsoft`, `phone`. Each must also be enabled in Firebase |
| `FIREBASE_WEB_CONFIG` | unset | Firebase web config as JSON. Overrides `firebase-web-config.json` |

## Code layout

- `src/rules.js` — authoritative Classic Ludo rules (dice outcome, legal moves, captures, forfeits, ranking).
- `src/firebase.js` — Firebase Authentication: verifies Firebase ID tokens (signature with Google's published keys, project, issuer, expiry).
- `src/pages/sign_in.html` — the browser sign-in page (Firebase web SDK).
- `firebase-web-config.json` — the Firebase web app config (public values, safe to commit).
- `src/accounts.js` — email/password accounts (scrypt hashes) and sign-in sessions (only SHA-256 token hashes stored).
- `src/tournaments.js` — single-elimination bracket logic (random seeding, byes, advancement).
- `src/game_server.js` — sessions, presence, rooms, matches, turn timers, tournament orchestration.
- `src/index.js` — HTTP + WebSocket wiring, `/health` and the admin API.

## Protocol v2

Connect by WebSocket. First message:

```json
{"type":"HELLO","display_name":"Guest","reconnect_token":"<optional>","session_token":"<optional>"}
```

The server replies `WELCOME` with the player ID, a reconnect token and, when the session token is valid, the signed-in `account`. Keep both tokens private.

**Account:** `REGISTER {email,password,display_name}`, `LOGIN {email,password}` → `AUTH_OK {session_token, account}`; `LOGOUT {session_token}`, `CHANGE_PASSWORD {old_password,new_password}` (signs out other devices), `UPDATE_PROFILE {display_name}`, `ACCOUNT`, `MY_HISTORY`, `LEADERBOARD`. Registering from a guest session adds that guest's earlier online results to the new account. Signing in on a second device moves the session there (`SESSION_REPLACED` is sent to the old one).

**Google and other providers (Firebase):** `SOCIAL_SIGN_IN_START {link}` → `SOCIAL_SIGN_IN_URL {url, state, poll_secret, providers}`. The app opens `url` (this server's `/auth/start` page) in the system browser. The page signs in with Firebase and posts the Firebase ID token to `/auth/complete`; the server verifies it and the waiting app receives `AUTH_OK` (or `SOCIAL_LINKED` when linking). If the app was in the background, it sends `SOCIAL_SIGN_IN_POLL {state, poll_secret}` to collect the result. `UNLINK_SOCIAL` removes the link from an account that also has an email and password. `WELCOME.social_sign_in` lists the offered providers.

**Players online:** `ONLINE_PLAYERS` → `PRESENCE {online_count, players}` (also pushed on changes); `INVITE_PLAYER {player_id}` sends the target an `INVITE` with the room code; `DECLINE_INVITE`.

**Rooms and matches:** `CREATE_ROOM`, `JOIN_ROOM`, `QUICK_MATCH` (starts automatically when full), `SET_READY`, `START_MATCH`, `ROLL_REQUEST`, `MOVE_REQUEST`, `RESYNC_REQUEST`, `LEAVE_ROOM` / `FORFEIT` (leaving a running match forfeits the seat), `REMATCH` (reopens a finished casual room).

**Tournaments:** `TOURNAMENT_LIST`, `TOURNAMENT_DETAIL {tournament_id}`, `TOURNAMENT_REGISTER`, `TOURNAMENT_WITHDRAW` → `TOURNAMENT_UPDATE`. Entering requires a signed-in account; a registered player cannot join casual rooms until they withdraw or are eliminated.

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

- **Turn timer:** after `RSLUDO_TURN_SECONDS` the server plays the turn (roll, or move the most advanced legal pawn). A player idle for more than 3 turns in a row forfeits.
- **Disconnects:** a player can reconnect to the same seat within 90 seconds; after that the seat is forfeited so the match can finish.
- **Forfeits:** a forfeited player ranks below everyone still racing. When only one player remains, they win.

## Tournaments

Free-entry single-elimination cups for 2-player Classic Ludo, with 4, 8 or 16 slots. Seeding is random and recorded; byes go to the first seeds. Each bracket match is a normal server-authoritative room, created automatically, and the verified winner advances. Results and an audit trail are stored in `tournaments.json`; champions and tournament counts appear on the leaderboard. A scheduled tournament starts at its start time with at least two players, otherwise it is cancelled. If the server restarts during a tournament, matches that were in progress are replayed from the start.

Admin API (requires `Authorization: Bearer $RSLUDO_ADMIN_KEY`):

```sh
curl -X POST https://HOST/admin/tournaments -H "Authorization: Bearer $KEY" -d '{"name":"Weekend Cup","capacity":8,"starts_at":"2026-12-20T12:00:00Z"}'
curl https://HOST/admin/tournaments -H "Authorization: Bearer $KEY"
curl -X POST https://HOST/admin/tournaments/ID/start -H "Authorization: Bearer $KEY"
curl -X POST https://HOST/admin/tournaments/ID/cancel -H "Authorization: Bearer $KEY" -d '{"reason":"Maintenance"}'
```

## Current limits

- Classic Ludo, 2 or 4 players. Tournaments use 2-player matches.
- Sign-in is email and password, or Firebase Authentication (Google by default; Facebook, Microsoft and phone once enabled). Password reset by email needs an email-sending provider and is not included yet.
- One server process with JSON storage. In-memory rooms are lost on restart (tournament matches are replayed). Use a transactional database and shared pub/sub before running several instances.
- No entry fees, prizes, chat, voice, spectators or Snakes & Ladders online.

Do not enable paid tournaments until the separate legal, store-policy, payment-provider and admin approval gates in `docs/ONLINE_TOURNAMENT_PRD.md` are met.

## Security notes

- WebSocket requests are rate-limited by remote IP and message type; sign-in attempts are also limited per email.
- Passwords are hashed with scrypt; sign-in failures return one generic message.
- Display names are stripped of control characters and capped at 18 characters. Public lists never include emails.
- Serve behind HTTPS/WSS. Back up the data directory.
