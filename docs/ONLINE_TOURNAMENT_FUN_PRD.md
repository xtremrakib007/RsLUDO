# RsLUDO Online, Tournaments, Saved Records & Player Enjoyment PRD

Status: Proposed product and implementation plan
Related: GitHub Issue #8 — https://github.com/xtremrakib007/RsLUDO/issues/8
Existing plans: ONLINE_ARCHITECTURE.md and ONLINE_MULTIPLAYER_AUTH_AUDIO_PRD.md

## 1. Product vision

Make RsLUDO a friendly, funny, social Ludo game that is enjoyable for quick casual matches and longer competitive sessions. Players should be able to play with friends online, join fair tournaments, keep their progress across devices, and have reasons to return without pressure, harassment, gambling, or pay-to-win advantages.

## 2. Scope and principles

- Keep current offline/pass-and-play games working without an internet connection.
- Add online play as an additional mode; do not make login mandatory for a casual offline match.
- Keep the server authoritative for dice, turn order, legal moves, captures, timers, and results.
- Save durable player, match, and tournament records on the backend.
- Preserve existing Classic Ludo and Team Ludo rules. Only expose a mode online after its end-to-end tests pass.
- No betting, wagering, cash prizes, or paid advantages that affect dice, movement, or winning chances.
- Use family-friendly humor. No insulting loser messages, toxic public chat by default, or violent/graphic effects.

## 3. Online multiplayer requirements

### Player journeys
1. Quick Match: find an available public match using compatible mode and player-count settings.
2. Create Room: choose Classic or Team Ludo, player count, rules, team assignments, and friendly-capture setting; receive a short room code and invite link.
3. Join Room: enter a code or open an invitation, then appear in the lobby.
4. Lobby: show player names/avatars, ready state, selected mode, teams, and host settings. Lock settings when the match starts.
5. Match: synchronize dice, turns, pawn movement, captures, timers, and match state for every participant.
6. Reconnect: restore the same player seat and canonical match state after temporary network loss, within a defined recovery window.
7. Results: show server-confirmed outcome, standings, statistics, rematch, and return-to-lobby actions.

### Fairness and reliability
- Clients send intents only, such as roll, move pawn, ready, or leave. They never submit a trusted dice result or complete board state.
- The backend validates turn ownership, legal moves, action sequence, and match completion.
- Give every action an idempotency key and every event a match ID, turn number, and server sequence.
- Reconnect by fetching a canonical snapshot and applying events after its sequence number.
- Define policies for disconnect grace period, turn timeout, abandoned rooms, host departure, server restart, and incomplete matches.
- Prevent duplicate room joins, duplicate tournament entries, duplicate result writes, and replayed actions.
- Provide block/report controls and rate limits for public matchmaking and invitations.

## 4. Tournament mode

### Initial release
- Tournament format: single elimination.
- Initial supported capacity: 4, 8, or 16 entrants; capacity must be selected when creating the tournament.
- Start with scheduled or host-started tournaments; do not promise always-on automated matchmaking until operations are reliable.
- Casual tournaments only in the first release: no entry fee, betting, cash prizes, or purchasable competitive advantage.
- A tournament may use Classic Ludo first. Enable Team Ludo tournaments only after team bracket and scoring tests pass.

### Tournament lifecycle
1. Create: organizer sets name, description, game mode, rules preset, capacity, start time or start condition, and visibility.
2. Register: players join using a public listing or invitation; show entrant count and registration deadline.
3. Seed: generate a bracket fairly; for an initial version use random seeding with a visible seed order.
4. Play: create each bracket match as a normal server-authoritative online room.
5. Advance: record the verified winner and advance them to the next bracket slot automatically.
6. Complete: store champion, runner-up, final bracket, match outcomes, and completion time.
7. Review: allow participants to inspect the final bracket and their own match history.

### Tournament rules
- The organizer cannot alter a bracket after the first match begins, except through an auditable admin correction.
- A player cannot occupy multiple slots in the same tournament.
- Define no-show, disconnect, draw, cancellation, and dispute handling before launch.
- Forfeit outcomes must be explicit and recorded with a reason; do not silently award wins.
- Use a transaction or equivalent atomic operation when recording a result and advancing a bracket.
- Keep an immutable event/audit trail for registration, seeding, match completion, advancement, cancellation, and admin correction.

## 5. Player profiles and persistent records

### Player profile
- Stable backend player ID independent of display name or login provider.
- Display name, optional avatar, account creation date, and privacy settings.
- Guest play remains possible. Explain that account linking is needed for cross-device recovery where applicable.
- Support safe account linking without overwriting or duplicating a guest profile.

### Match history
Save at minimum:
- Match ID, mode, rules version, start/end timestamps, and completion status.
- Player IDs, display-name snapshots, seat/team assignments, and finishing positions.
- Server-confirmed winner/result, captures, completed pawns, and relevant match statistics.
- Tournament ID and bracket match ID when the match belongs to a tournament.
- Result source/status: completed, forfeited, cancelled, or abandoned.

### Tournament history
Save tournament ID, title, organizer, mode, rules version, capacity, entrants, seed order, bracket, match IDs, final standings, champion, status, and timestamps.

### Privacy and data integrity
- Players can view their own full history; public profile fields are controlled by privacy settings.
- Never expose email addresses, phone numbers, authentication tokens, or private account details in public leaderboards.
- Provide account deletion and retention rules consistent with the account/authentication PRD.
- Store authoritative records server-side; the client may cache read-only summaries but cannot edit results.
- Use unique constraints/idempotency to prevent duplicate match and tournament records.

## 6. Make the game fun and memorable

Prioritize these features in this order:

### A. Personality and reactions
- Give each pawn a small set of expressive idle, walk, celebrate, surprised, dizzy, and friendly capture reactions.
- Add short, varied victory dances and team celebrations.
- Use playful, non-verbal reactions instead of floating K.O./KILL text.
- Add a few selectable pawn skins, hats, trails, and victory poses. Keep cosmetics visual-only.

### B. Funny but clear game feedback
- Add multiple short sound variants for dice, footsteps, pawn selection, safe-square arrival, home entry, capture, extra turn, no legal move, and victory.
- Synchronize each sound to the actual animation frame/event; avoid repeated identical sounds and overlapping audio spam.
- Use subtle screen shake, squash-and-stretch, confetti, stars, and impact effects sparingly so the board remains readable.
- Add master, music, and SFX volume settings plus mute and optional vibration.
- Make all essential cues understandable with sound disabled; provide visual feedback and accessibility options.

### C. Social play
- Private rooms with invite links/codes and a friends list.
- Quick rematch and rematch-with-same-players.
- Prewritten quick-chat phrases and friendly emotes first; add free-text chat only with mute, block, report, and moderation controls.
- Team Ludo celebrations, teammate reactions, and clear team status.
- Optional spectator mode only after privacy, anti-cheat, and server capacity are designed.

### D. Short-term goals and progression
- Daily missions that reward cosmetic unlock progress, such as play two matches or finish a match with a friend.
- Weekly themed challenges and rotating board themes.
- Achievements for varied play styles, teamwork, comebacks, and fair play.
- XP/levels for participation and milestones, not for buying stronger dice or better odds.
- Streaks should be forgiving and optional; do not punish players for taking breaks.

### E. Variety without damaging fairness
- Optional quick-match duration presets only if they preserve recognizable Ludo rules.
- Rotating visual board themes and seasonal decorations.
- Casual custom rules in private rooms, clearly labelled and never mixed with ranked matchmaking.
- Ranked mode only after anti-cheat, matchmaking rating, disconnect handling, and sufficient player population are ready.

### F. Accessibility and comfort
- Clear turn indicator and legal-move highlighting.
- Adjustable animation speed and reduced screen motion.
- Color-independent player identification using icons/patterns as well as colors.
- Readable text, safe touch targets, and support for smaller Android screens.
- No forced sound, flashing effects, or long unskippable celebration sequences.

## 7. Suggested technical architecture

Keep the existing Godot client and rules/presentation separation. Extend the planned network boundary rather than placing network calls throughout UI scripts.

Client service boundaries:
- AuthService: guest session, provider sign-in/linking, token refresh, sign-out.
- MultiplayerService: quick match, room creation/join, lobby, invitations, presence, reconnect.
- MatchProtocol: versioned messages, action IDs, server sequence numbers.
- MatchStateReducer: apply authoritative snapshots/events to the local presentation.
- TournamentService: browse/create/register/withdraw, bracket, standings, history.
- PlayerRecordService: profile, match history, achievements, privacy settings.
- AudioManager and CharacterPresentation: consume game events without changing game rules.

Backend responsibilities:
- Identity verification and stable player identity.
- Authoritative match engine and secure dice generation.
- Room/match lifecycle and reconnect state.
- Tournament registration, bracket generation, result validation, and atomic advancement.
- Persistent match/tournament records and audit events.
- Rate limits, moderation, reporting, monitoring, backups, and data deletion.

Backend selection should follow a short technical spike comparing the existing documented options (Nakama or a headless Godot server) against the current Godot 4.4 project, identity-provider support, hosting budget, operations effort, and expected concurrent users. Do not commit to a paid service before a cost estimate and small prototype.

## 8. Delivery roadmap and GitHub PR plan

### PR 1 — Contract and test foundation
- Audit the current scripts/net boundary, MatchState serialization, GameEvent model, and existing test runner.
- Define versioned request/event schemas and deterministic state snapshot format.
- Add serialization, compatibility, and event-order tests.
- Deliverable: protocol document and passing offline regression tests; no online UI yet.

### PR 2 — Backend prototype and identity
- Select and deploy a small development backend after the technical spike.
- Implement guest identity and secure token exchange; preserve existing login decisions from the account PRD.
- Add health checks, environment-based configuration, and secrets outside the Godot client/repository.
- Deliverable: two development clients can authenticate and reach the service.

### PR 3 — Private online rooms
- Create/join room by code, lobby, ready state, host settings, and leave handling.
- Add room expiry and duplicate-join protection.
- Deliverable: two or four clients can enter the same lobby reliably.

### PR 4 — Authoritative online match
- Move dice generation and move validation to the server.
- Synchronize event stream and snapshots; add turn timers and reconnect handling.
- Test latency, duplicate requests, stale actions, app backgrounding, and server restart.
- Deliverable: complete fair online matches with server-confirmed results.

### PR 5 — Player profile and match history
- Add profile read/update, server-side match records, history UI, and basic statistics.
- Add account linking/recovery tests and privacy controls.
- Deliverable: match history remains after logout, reinstall, and sign-in on another device.

### PR 6 — Tournament service and bracket UI
- Implement create/register/withdraw, capacity limits, seeding, single-elimination bracket, and tournament match rooms.
- Add atomic result recording and winner advancement.
- Add no-show, disconnect, cancellation, and dispute policy.
- Deliverable: a 4/8/16-player tournament can complete and remain viewable.

### PR 7 — Fun and retention polish
- Add varied character reactions, victory/team celebrations, emotes/quick chat, cosmetic-only rewards, missions, and achievements.
- Add accessibility controls and audio/animation settings.
- Deliverable: polished casual experience without changing competitive fairness.

### PR 8 — Security, performance, and Android release
- Run automated tests and multiplayer load/abuse tests.
- Verify privacy, reporting/blocking, moderation, backups, monitoring, and cost alerts.
- Test on real Android devices and weak/unstable mobile connections.
- Build and upload a debug APK artifact for owner testing; do not announce release readiness until validation passes.

## 9. Acceptance criteria

- Offline pass-and-play remains usable with no network.
- Players can create/join online rooms and finish supported matches with consistent server-authoritative state.
- Reconnection restores the same seat and match when within the recovery window.
- Completed match results and player history persist across app restarts and devices.
- A tournament can register players, generate a valid bracket, progress winners, finish, and preserve final standings.
- Duplicate actions/results/entries are rejected safely.
- Public records reveal no private authentication information.
- Fun features are optional or non-intrusive, accessible, and cosmetic-only where monetized.
- Automated tests cover rules, protocol, reconnects, bracket progression, persistence, and failure handling.
- Android debug APK is tested on physical devices before a release claim.

## 10. Decisions to confirm before implementation

1. Online player count: start with 2-player and 4-player Classic; enable 4-player Team Ludo after its online tests pass.
2. Tournament ownership: allow players to create casual tournaments; add admin-hosted featured tournaments later.
3. Tournament start: scheduled start or organizer-start when full; define no-show policy before launch.
4. Public chat: start with preset phrases and emotes; postpone free-text chat until moderation is ready.
5. Ranked play: defer until the casual online service is stable and anti-cheat/ratings are tested.
6. Monetization: cosmetics only; never sell dice advantages, extra moves, or competitive boosts.

## 11. Current implementation status

- Existing repository documentation describes online play as planned, not implemented.
- Issue #8 tracks online multiplayer, tournaments, and persistent records.
- This PRD is a planning artifact only. It does not mean backend services, online matches, tournaments, or APK changes have been implemented.
- Start with PR 1 and keep offline regression tests green before introducing networking.
