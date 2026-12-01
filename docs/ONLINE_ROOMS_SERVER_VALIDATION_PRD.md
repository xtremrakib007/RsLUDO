# RsLUDO Online Rooms & Server-Authoritative Match Foundation

Status: Technical PRD and delivery breakdown
Scope: First implementation phase for online private rooms and fair, server-validated Classic Ludo matches
Related: Issue #8 (online multiplayer, tournaments and saved records); ONLINE_ARCHITECTURE.md; ONLINE_MULTIPLAYER_AUTH_AUDIO_PRD.md
Target: Godot 4.4 Android and web clients; backend-neutral protocol

## 1. Executive decision

Build the smallest reliable online foundation in this order:

1. Define a versioned match protocol and canonical state snapshot.
2. Prove that the existing Classic Ludo rules can run authoritatively on a trusted server.
3. Establish guest identity and authenticated sessions without embedding secrets in the client.
4. Create private rooms with room codes, lobby readiness and host-controlled match settings.
5. Start and complete a two- or four-player Classic Ludo match using server-generated dice and server-validated moves.
6. Recover from reconnects using a canonical snapshot plus ordered events.

This phase is not the tournament release, ranked matchmaking, public chat, voice chat, spectator mode, or a complete account-provider rollout. Those depend on a reliable online match lifecycle.

Offline and pass-and-play remain fully usable without network access. Online is an additional mode. A failed connection must never corrupt or block a local match.

## 2. Existing repository foundation and gaps

Verified from the current main branch:

- scripts/core/ludo_rules.gd contains the core Classic Ludo rules as functions over MatchState and produces GameEvent objects.
- scripts/core/match_state.gd holds seats, pawn progress, turn, phase, last roll, consecutive sixes and finish order.
- scripts/core/game_event.gd defines typed gameplay events such as ROLLED, PAWN_MOVED, PAWN_CAPTURED, TURN_PASSED and GAME_OVER.
- scripts/core/ludo_rules_config.gd already has to_dict/from_dict for rules configuration.
- scripts/core/local_match.gd currently owns the local Dice and calls LudoRules directly.
- scripts/net/online_service.gd is only a placeholder; is_available() returns false and no network transport exists.
- The rules engine rejects illegal pawn selections by checking the legal move list, but the online boundary must additionally validate actor identity, dice range, turn ownership, sequence, request replay and match lifecycle.

Required foundations not yet present in the inspected files:

- MatchState to_dict/from_dict with strict validation and a schema version.
- A versioned wire envelope for client intents and server events.
- Stable server-side player/session identity and room membership.
- Server-owned secure dice generation; clients must never submit dice values.
- Server action idempotency, monotonic event sequence numbers and canonical reconnect snapshots.
- Persistent online match result storage and operational monitoring.

Do not describe the placeholder as working online multiplayer.

## 3. Goals and non-goals

### Goals

- Private rooms created by a host and joined by short room code or invite link.
- Two- and four-player Classic Ludo only in the first playable online release.
- Guest entry for casual play; account linking can be added without changing the player identity model.
- Server-authoritative dice, turn order, legal moves, captures, safe squares, home entry, finish order and final results.
- Lobby configuration is frozen when the match starts.
- Reconnect returns a player to the same seat and current canonical match.
- Duplicate, stale, out-of-turn, malformed and forged actions are rejected safely.
- Persist completed online match summaries on the backend.
- Keep offline/local game flow unchanged.

### Non-goals for this phase

- Tournament brackets, entry fees, cash prizes, betting or any wallet.
- Ranked matchmaking or skill rating.
- Free-text chat, voice, spectators or social feed.
- Snakes & Ladders online until it has its own authoritative rules and test coverage.
- Team Ludo online until team victory, friendly-capture configuration and all team-specific rules have server-side tests. The room protocol must be extensible for teams, but do not expose an unverified mode.
- Replacing or rewriting the existing offline rules engine.

## 4. Product flow

### 4.1 Create room

1. Player chooses Online > Create Private Room.
2. Client requests a room using a supported mode, player count and rules preset.
3. Server creates a room ID and short, non-sequential join code with expiry.
4. Host receives a seat and enters the lobby.
5. Host can invite others using a shareable link/code.
6. Room shows occupied seats, player display names, ready status and locked settings.
7. Host starts only when all required seats are occupied and ready.

Initial room settings:
- Mode: Classic Ludo.
- Players: 2 or 4.
- Rules: server-approved rules preset; custom rule payloads are not accepted from clients in v1.
- Friendly capture: not applicable to Classic solo mode; preserve a future setting slot for Team mode but do not show it yet.
- Room visibility: private/invite only.
- Host departure: transfer host to the earliest remaining connected player; if no players remain, close the room after a short grace period.

### 4.2 Join room

- Normalize and validate join codes server-side.
- Reject expired, full, started, closed or banned rooms with safe user-facing errors.
- A player cannot occupy multiple seats in one room.
- Repeated join requests with the same idempotency key return the same result.
- A reconnecting player reclaims their existing seat; they must not be treated as a new entrant.

### 4.3 Ready and start

- Each seat has connected, ready and player identity state.
- Host can remove a player before start; removal is audited.
- Start requires exactly the selected player count and all seats ready.
- Server creates the initial MatchState from server-approved settings.
- Server publishes MATCH_STARTED with match ID, protocol version, rules version and initial snapshot.
- Once started, mode, seats and rules cannot be changed by the host.

### 4.4 Match actions

Supported client intents:
- ROLL_REQUEST: request a dice roll for the authenticated player's current turn.
- MOVE_REQUEST: request movement of a pawn by pawn index.
- LEAVE_MATCH: explicitly leave the active match.
- RESYNC_REQUEST: request a fresh canonical snapshot.

The client never sends a dice result, pawn destination, complete board state, winner, capture result or finishing position.

Server validates each intent, applies the rules, persists the resulting state/event sequence, and broadcasts authoritative events. Clients animate only from accepted server events. Local animation timing must not determine game state.

### 4.5 Reconnect and disconnect

- A temporary disconnect marks the seat disconnected but does not immediately remove the player.
- The server starts a configurable reconnect grace period (initial proposal: 90 seconds; make it server configuration, not a client rule).
- Reconnect authenticates the same stable player identity and reclaims the same seat.
- Server returns current snapshot and latest event sequence; client discards stale local prediction and applies the canonical state.
- If grace expires, apply the published timeout policy: for v1, mark the match as abandoned unless a complete, tested automatic-turn policy is approved. Do not invent an automatic bot takeover.
- Online matches do not pause. Offline pause behaviour remains unchanged.

## 5. Server-authoritative rules and security

### 5.1 Trust boundary

Trusted:
- Server-side identity verification.
- Server room membership and seat assignment.
- Server dice generator.
- Server MatchState and LudoRules execution.
- Server clock, turn deadline and event sequence.
- Server result and match-history writes.

Untrusted:
- All client-supplied fields, including display name, room code, seat, pawn index, action ID, timestamps and cached state.
- Client animation completion and reported dice face.
- Client-reported match result or capture.

### 5.2 Roll validation

For ROLL_REQUEST, server must:
1. Authenticate session and resolve player ID.
2. Resolve active room/match and player seat from server membership; ignore any client seat claim.
3. Verify match status is active and state phase is AWAITING_ROLL.
4. Verify authenticated player owns current turn.
5. Verify action ID has not already been processed.
6. Generate an unbiased integer in the inclusive range 1..6 using the backend's cryptographically secure random source.
7. Apply LudoRules.apply_roll on the server.
8. Persist updated state and events atomically, assign increasing sequence numbers, and broadcast accepted events.

A client-provided roll field must cause rejection. A duplicate action ID returns the original outcome and must not roll again.

### 5.3 Move validation

For MOVE_REQUEST, server must:
1. Authenticate player and resolve seat from membership.
2. Verify active match, AWAITING_MOVE phase and current-turn ownership.
3. Verify pawn index is an integer in the allowed range.
4. Compute legal moves from the canonical server state and last server-generated roll.
5. Select a legal move by server seat and pawn index; never accept client from/to positions.
6. Apply the move using the existing rules engine.
7. Persist state and generated events atomically and broadcast them with server sequence numbers.

Reject stale, out-of-turn, illegal, duplicate or malformed requests without mutating state. Do not leak internal stack traces or secrets in error messages.

### 5.4 Idempotency and ordering

- Each client action includes a random action_id generated once per user action and reused on retry.
- Unique key: match_id + player_id + action_id.
- Each accepted server event includes match_id, sequence, turn_number, event_type and validated event_data.
- Sequence numbers increase monotonically per match.
- The server must commit state, action outcome and event records atomically, or use a recoverable transaction/outbox pattern.
- If the same action is retried, return the recorded result.
- If a client submits an event sequence older than the server's current state, reject it and require resync.

### 5.5 Rate limits and abuse prevention

- Rate-limit room creation, join-code guesses, invites and action requests per account, IP/session and device signal as appropriate.
- Use high-entropy room codes, short expiry and attempt throttling; do not expose room enumeration.
- Validate payload size, type, protocol version and allowed enum values.
- Never log access tokens, provider tokens, passwords, OTP values or full private invite credentials.
- Add admin-only room termination and auditable moderation hooks before public matchmaking is enabled.

## 6. Protocol contract (v1)

Use JSON initially for readability and web compatibility. Binary encoding is not required for turn-based Ludo. Transport may be WebSocket for live room events plus HTTPS for session/bootstrap and history; backend spike must confirm the exact implementation.

### 6.1 Common envelope

Every message includes:
- protocol_version: integer, initially 1.
- message_id: unique message identifier.
- message_type: defined enum.
- room_id or match_id where applicable.
- sent_at: client timestamp for diagnostics only; never trusted for game decisions.
- payload: typed message body.

Server-originated messages additionally include:
- server_sequence: monotonic sequence for match events.
- server_time: server timestamp.
- request_message_id: correlation to a client request when applicable.

### 6.2 Client message types

- CREATE_ROOM { mode_id, player_count, rules_preset_id }
- JOIN_ROOM { join_code }
- SET_READY { ready }
- START_MATCH {}
- ROLL_REQUEST { action_id }
- MOVE_REQUEST { action_id, pawn_index }
- LEAVE_ROOM {}
- LEAVE_MATCH {}
- RESYNC_REQUEST { last_server_sequence }

No client message may contain authoritative dice, destination progress, full MatchState, capture list, winner or result.

### 6.3 Server message types

- ROOM_CREATED { room_id, join_code, expires_at, seat }
- ROOM_SNAPSHOT { room, players, settings, status }
- PLAYER_JOINED / PLAYER_LEFT / PLAYER_READY_CHANGED
- MATCH_STARTED { match_id, rules_version, state_schema_version, snapshot, server_sequence }
- MATCH_EVENT { match_id, server_sequence, turn_number, event_type, event_data }
- MATCH_SNAPSHOT { match_id, snapshot, latest_sequence }
- ACTION_REJECTED { request_message_id, reason_code, retryable }
- PLAYER_DISCONNECTED / PLAYER_RECONNECTED
- MATCH_COMPLETED { result_id, ranking, result_status }
- ROOM_CLOSED { reason_code }

Use stable machine-readable reason codes and separately localized user-facing strings.

## 7. State snapshot and replay format

Add explicit, validated serialization rather than serializing arbitrary Godot objects or Resources.

MatchState snapshot v1 fields:
- schema_version
- seats (ordered integer array)
- progress (seat-keyed four-element pawn arrays)
- turn_index
- phase (stable string enum, not an implicit enum ordinal)
- last_roll
- consecutive_sixes
- finish_order
- rules (validated LudoRulesConfig.to_dict())
- rules_version
- match_id
- current_server_sequence

Validation requirements:
- Exact supported schema version or an explicit migration path.
- Seats are unique and supported by the selected match mode.
- Every seat has exactly four pawn progress values.
- Pawn progress is within IN_BASE..FINISH_PROGRESS.
- turn_index is in range.
- phase is a known stable string.
- last_roll is 0..6; a move phase requires a valid last roll.
- finish_order contains unique seats from seats.
- Rules pass LudoRulesConfig.validate().
- State must satisfy cross-field invariants; malformed snapshots are rejected, never partially loaded.

GameEvent serialization must map event types to stable string names and validate required fields and types. Do not persist Type enum integer ordinals as a public wire contract because code reordering can break compatibility.

Reconnect algorithm:
1. Client sends last_server_sequence.
2. Server returns a canonical snapshot at sequence S.
3. Server sends events with sequence greater than S in order, or returns only the snapshot if the requested history is no longer retained.
4. Client atomically replaces its cached state with the snapshot and applies events in strict sequence.
5. Any gap, duplicate with conflicting content or unknown required event type triggers another resync; never guess missing game state.

## 8. Backend decision and deployment gate

Existing repo docs mention Nakama and a headless Godot server. Do not select a production backend based only on familiarity.

Run a time-boxed technical spike comparing:
- Nakama authoritative matches plus its account/session and room features.
- A headless Godot 4.4 server reusing LudoRules and MatchState.
- Optional managed identity provider integration, if it can be safely verified server-side.

Score each option on:
- Reuse of current GDScript rules and event types.
- Android and browser client compatibility.
- Secure random dice and authoritative execution.
- WebSocket stability and reconnect support.
- Deployment complexity, backups, monitoring and patching.
- Estimated monthly cost at low usage and at 100 / 1,000 concurrent players.
- Provider login compatibility and account linking.
- Ease of automated integration testing.

Deliver a short ADR with selected option, monthly cost assumptions, risks and rollback plan. Start with a development environment and strict usage caps. No production credentials in GitHub or the Godot project.

### Identity provider conflict to resolve

The repository's online docs currently differ on login scope: ONLINE_ARCHITECTURE.md records Google/Facebook as the initial social options and phone as deferred, while ONLINE_MULTIPLAYER_AUTH_AUDIO_PRD.md lists Google, Facebook, Microsoft, email and phone. This phase must keep AuthService provider-agnostic and start with a guest/session adapter. Before enabling permanent sign-in, record one explicit provider matrix and the chosen identity backend in an ADR. Do not silently remove the broader requested options or ship unconfigured buttons.

## 9. Client architecture changes

Keep transport out of gameplay and UI scripts. Introduce or formalize:
- AuthService: guest session, verified identity token exchange, refresh and sign-out.
- OnlineTransport: connection lifecycle, send/receive, heartbeat and reconnect.
- OnlineService: public room/match API consumed by screens.
- MatchProtocol: versioned encode/decode and schema validation.
- MatchStateCodec: snapshot serialization and validation.
- MatchEventReducer: apply authoritative server events to client state.
- OnlineMatchController: convert user input into intents and render accepted events.
- OnlineStatusModel: connection state, seat state and user-safe error codes.

LocalMatch remains the owner of offline Dice and local rules execution. OnlineMatchController must not call local Dice or locally decide legal outcomes. Reuse presentation/animation code by feeding it validated server events.

Feature flag online mode. If the backend is unavailable, show a clear retry/offline choice; never silently switch an online match to a local match.

## 10. Persistence model

Minimum backend records:
- Player: stable player_id, auth identities, created_at, privacy flags.
- Room: room_id, join_code_hash, host_player_id, mode, settings, status, expiry.
- RoomMember: room_id, player_id, seat, ready, connection status, joined_at.
- Match: match_id, room_id, rules_version, state_schema_version, status, started_at, ended_at, current_sequence.
- MatchAction: match_id, player_id, action_id, request type, accepted/rejected result, created_at.
- MatchEvent: match_id, sequence, event type, validated event data, server timestamp.
- MatchResult: result_id, match_id, ranking, player stats, result status, completed_at.

Store only what is needed. Public profiles must not expose email, phone, auth provider identifiers or tokens. Apply retention and account-deletion rules from the account/authentication PRD. Results are server-written and immutable except for audited administrative correction.

## 11. Delivery plan and GitHub task breakdown

### Epic A — Protocol and serialization

- [ ] A1. Audit rules/state/event invariants and document the supported Classic Ludo rules version.
- [ ] A2. Implement MatchStateCodec v1 with strict to_dict/from_dict validation.
- [ ] A3. Implement stable GameEvent string serialization and schema validation.
- [ ] A4. Add protocol envelope types, version negotiation and reason-code catalogue.
- [ ] A5. Add round-trip, malformed payload, unknown version and backwards-compatibility tests.
- [ ] A6. Add deterministic replay tests: same initial state plus same accepted events yields same final state.

### Epic B — Backend spike and identity boundary

- [ ] B1. Prototype Nakama authoritative match and headless Godot server with the same scripted two-client test.
- [ ] B2. Measure Android and web connectivity, reconnect behaviour and low-usage hosting cost.
- [ ] B3. Write and approve ADR selecting backend and identity provider boundary.
- [ ] B4. Create dev environment, TLS endpoint, health check, secret storage and cost alerts.
- [ ] B5. Implement guest session issuance and server-side token verification; do not embed admin credentials in client.
- [ ] B6. Add AuthService interface and tests without hardcoding unresolved provider choices.

### Epic C — Private rooms and lobby

- [ ] C1. Implement create room, secure join code, expiry and room lookup.
- [ ] C2. Implement join/leave, seat assignment and duplicate-join protection.
- [ ] C3. Implement lobby snapshots, ready state and host transfer.
- [ ] C4. Validate player count and supported Classic Ludo rules preset.
- [ ] C5. Start match only when all seats are occupied and ready; freeze settings.
- [ ] C6. Add Android/web lobby UI, loading states and safe error handling.

### Epic D — Authoritative match

- [ ] D1. Implement server-owned secure dice generation and roll validation.
- [ ] D2. Implement server-side legal move calculation and pawn-index-only move requests.
- [ ] D3. Persist actions/events/state atomically with idempotency keys and sequence numbers.
- [ ] D4. Broadcast validated events and snapshots to all connected clients.
- [ ] D5. Add turn timeout policy and configurable reconnect grace period.
- [ ] D6. Implement reconnect, snapshot replacement and event replay.
- [ ] D7. Add result calculation and immutable match result write.

### Epic E — Quality, security and rollout

- [ ] E1. Add two/four-client integration tests and protocol fuzz/malformed-input tests.
- [ ] E2. Test duplicate, stale, out-of-turn, replayed and forged dice/move actions.
- [ ] E3. Test packet loss, latency, app background/foreground, reconnect expiry and server restart.
- [ ] E4. Test Android phones/tablets and browser builds independently.
- [ ] E5. Verify offline play with no network and backend outage.
- [ ] E6. Add structured monitoring, rate limits, backups, cost alerts and privacy review.
- [ ] E7. Enable online feature flag for internal testing only after all release gates pass.

## 12. Acceptance criteria for first online beta

- Two Android clients can create/join a private Classic Ludo room, ready up and start a match.
- Four clients can complete a four-player match.
- All clients show identical dice, turn, pawn positions, captures and final ranking.
- A client cannot force a dice value, move another seat's pawn, submit a destination, replay an action or write a result.
- Duplicate action retries do not produce duplicate rolls, moves or result records.
- A reconnecting player returns to the same seat and receives a canonical current state.
- Invalid protocol versions and malformed snapshots are rejected safely.
- Match history is stored server-side and survives app restart and device change after the player signs in/links an account.
- Offline and pass-and-play remain functional with network disabled.
- No public matchmaking, Team mode or Snakes & Ladders mode is exposed until each has its own completed acceptance tests.
- No secrets, service account keys, provider tokens, passwords or OTP values are present in the client or repository.

## 13. Release gates and rollout

1. Unit tests for codec, event schema and rules regression pass.
2. Backend integration tests pass for two and four players.
3. Security tests prove clients cannot forge dice, moves, seats or results.
4. Reconnect and server restart recovery tests pass.
5. Android and browser smoke tests pass.
6. Internal testing is limited to private rooms with usage/cost caps.
7. Expand availability only after monitoring, moderation and privacy controls are operational.

The first delivery is complete only when a real two-device online match succeeds end to end. A PRD, mock lobby, successful web build or APK build alone is not evidence that online multiplayer works.
