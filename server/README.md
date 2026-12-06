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

## Protocol v1

Connect by WebSocket. First message:

```json
{"type":"HELLO","display_name":"Guest"}
```

The server returns `WELCOME` with an opaque player ID and reconnect token. Keep the token private and reuse it after reconnect.

Client commands: `CREATE_ROOM`, `JOIN_ROOM`, `QUICK_MATCH`, `SET_READY`, `START_MATCH`, `ROLL_REQUEST`, `MOVE_REQUEST`, `RESYNC_REQUEST`, `LEAVE_ROOM`.

The client never supplies a dice result, destination progress, capture list, ranking, or winner. The server generates dice using Node's cryptographic random source, applies the Classic Ludo rules, broadcasts canonical snapshots, and persists completed match summaries.

## Current MVP limits

- Classic Ludo, 2 or 4 players only.
- Private room codes and simple random matchmaking.
- Guest identity only; provider sign-in (Google, Facebook, Microsoft, email and phone) is a later identity-provider integration.
- One server process; reconnect tokens restore a player's room seat while the process is running.
- Completed match history is persisted locally by the service.
- No tournaments, entry fees, prizes, chat, voice, or Snake & Ladders online yet.

Do not enable paid tournaments until the separate legal, store-policy, payment-provider and admin approval gates in `docs/ONLINE_TOURNAMENT_PRD.md` are met.


## Phase 2 hardening notes

- WebSocket requests are rate-limited by remote IP and message type (room creation, join-code attempts, matchmaking, handshake and general actions).
- Guest display names are stripped of control characters and capped at 18 characters.
- Join codes are normalized and validated as exactly eight hexadecimal characters before lookup.
- Waiting rooms expire after 30 minutes; completed rooms are cleaned up after a short retention window. Reconnect grace remains 90 seconds.
- `/health` reports uptime, active rooms, active matches and connected guest sessions; it contains no player-identifying data.
- Lobby UI provides copy-room-code and leave-room actions; reconnect reuses the locally stored guest reconnect token.

This is still a single-process MVP. In-memory rooms and guest sessions are lost on server restart, and JSON result storage is not suitable for multi-instance production. Configure HTTPS/WSS, persistent transactional storage, monitoring, backups and abuse controls at the hosting layer before public launch. No live server URL or provider authentication is included by this PR.
