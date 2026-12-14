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

## Code layout

- `src/rules.js` — authoritative Classic Ludo rules (dice outcome, legal moves, captures, forfeits, ranking).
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

**Players online:** `ONLINE_PLAYERS` → `PRESENCE {online_count, players}` (also pushed on changes); `INVITE_PLAYER {player_id}` sends the target an `INVITE` with the room code; `DECLINE_INVITE`.

**Rooms and matches:** `CREATE_ROOM`, `JOIN_ROOM`, `QUICK_MATCH` (starts automatically when full), `SET_READY`, `START_MATCH`, `ROLL_REQUEST`, `MOVE_REQUEST`, `RESYNC_REQUEST`, `LEAVE_ROOM` / `FORFEIT` (leaving a running match forfeits the seat), `REMATCH` (reopens a finished casual room).

**Tournaments:** `TOURNAMENT_LIST`, `TOURNAMENT_DETAIL {tournament_id}`, `TOURNAMENT_REGISTER`, `TOURNAMENT_WITHDRAW` → `TOURNAMENT_UPDATE`. Entering requires a signed-in account; a registered player cannot join casual rooms until they withdraw or are eliminated.

The client never supplies a dice result, destination, capture list, ranking or winner.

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
- Sign-in is email and password. Google, Facebook, Microsoft and phone sign-in need provider credentials and server-side token verification and are not included. Password reset by email needs an email-sending provider and is not included yet.
- One server process with JSON storage. In-memory rooms are lost on restart (tournament matches are replayed). Use a transactional database and shared pub/sub before running several instances.
- No entry fees, prizes, chat, voice, spectators or Snakes & Ladders online.

Do not enable paid tournaments until the separate legal, store-policy, payment-provider and admin approval gates in `docs/ONLINE_TOURNAMENT_PRD.md` are met.

## Security notes

- WebSocket requests are rate-limited by remote IP and message type; sign-in attempts are also limited per email.
- Passwords are hashed with scrypt; sign-in failures return one generic message.
- Display names are stripped of control characters and capped at 18 characters. Public lists never include emails.
- Serve behind HTTPS/WSS. Back up the data directory.
