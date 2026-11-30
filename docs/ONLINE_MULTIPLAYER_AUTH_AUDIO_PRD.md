# RsLUDO Online Multiplayer, Account Access & Audio Upgrade

Status: Approved implementation requirements  
Branch: `feature/online-multiplayer-auth-audio`

## Product decisions

- Online multiplayer: required.
- Guest access: required; players can start without registering.
- Sign-in methods: Facebook, Google (Gmail), Microsoft (Hotmail/Outlook), email/password, and phone number with OTP.
- Guest account upgrade: required. Preserve guest profile and eligible progress when linking a permanent sign-in method.
- Game modes: Ludo and Snakes & Ladders remain supported where currently implemented; online matchmaking must only expose modes that pass end-to-end tests.
- Team play: custom team selection; friendly capture is enabled by default but the host can choose enabled/disabled before the match starts.
- Funny/cartoon sound effects: required for all meaningful gameplay actions, not only dice and captures.

## 1. Player experience

### Welcome and account entry
Show clear actions:
1. Continue as Guest
2. Continue with Google
3. Continue with Facebook
4. Continue with Microsoft
5. Continue with Email
6. Continue with Phone

Guest access must not be a dead-end or force a login before a casual match. Explain which benefits require an account (cross-device recovery, friends, persistent profile/rank, and account recovery). Offer account linking from profile/settings and at appropriate save points without interrupting a match.

### Identity and account linking
- Treat the backend user ID as the stable player identity; provider email is not the primary key.
- Support anonymous/guest identity creation and secure linking to a permanent provider.
- Detect an existing account before linking and provide a safe sign-in/merge flow; never silently overwrite progress.
- Prevent duplicate profiles when the same person uses multiple providers. Offer explicit account linking after the user proves control of both identities.
- Microsoft login covers Outlook.com and Hotmail addresses through Microsoft identity; do not implement Hotmail as a separate provider.
- Email flow: registration, verification, sign-in, password reset.
- Phone flow: E.164 phone formatting, OTP resend cooldown, attempt limits, abuse protection, and clear country-code selection.
- Provide sign-out, account deletion request/flow, privacy policy and terms links.
- Never store provider passwords or OTP values in the game database or logs.

## 2. Online multiplayer

### Core flows
- Quick Match: join a suitable public room.
- Create Private Room: create a short room code/link and invite friends.
- Join Private Room: enter code or open invite link.
- Room lobby: show players, ready status, selected mode, team assignment, and host controls.
- Reconnect: restore a disconnected player to the same seat while the match is recoverable.
- Match end: server-confirmed result, winner, scores, and rematch option.
- Guest players may join public and private casual matches. Apply anti-abuse/rate limits; do not require a permanent account merely to play.

### Game rules and fairness
- Server is authoritative for turn order, dice result, legal moves, captures, safe squares, home entry, team rules, timers, and final result.
- Clients send player intents (roll/move/ready), never trusted final board state or dice values.
- Use secure random dice generated server-side. Reject out-of-turn, duplicate, stale, and illegal actions.
- Attach match ID, turn number, action ID, and server sequence to events to make retries idempotent.
- Reconnect by fetching the canonical room snapshot and replaying newer events.
- Handle timeout, player disconnect, abandoned rooms, host departure, and server restart explicitly.
- Do not introduce wagering, cash prizes, or wallet functionality as part of this multiplayer scope.

### Suggested architecture
Keep the Godot game client separate from transport/provider details:
- `AuthService`: guest session, provider sign-in, token refresh, account linking, sign-out.
- `MultiplayerService`: matchmaking, room lifecycle, invites, ready state, reconnect.
- `MatchProtocol`: versioned typed messages and validation.
- `MatchState`: canonical state snapshot and event reducer.
- `AudioManager`: gameplay/UI sound playback and user settings.

Use an authoritative multiplayer backend (Nakama or an equivalent maintained realtime game backend) for matchmaking, room presence and server-validated turn-based matches. Use a trusted identity layer for the requested providers (Firebase Authentication or an equivalent identity service); exchange verified identity tokens server-side before creating a game session. Final backend choice must be confirmed against the existing Godot version, hosting budget, web export compatibility, and provider SDK support before implementation. Never put service-account credentials or admin secrets in the Godot client.

## 3. Funny sound effects for everything

Build one centralized AudioManager and route all sound playback through it. Preload short effects, pool players, throttle repeated events, and respect browser/mobile audio activation rules.

| Event | Audio direction |
|---|---|
| UI button / menu | Soft pop, boop, click |
| Dice button | Springy cartoon launch |
| Dice rolling | Funny rattling/tumbling loop, stopped on result |
| Dice landing | Clear clack/pop with subtle pitch variation |
| Pawn selecting | Tiny squeak or pluck |
| Each pawn step | Light cartoon footstep / tap, rate-limited |
| Pawn reaches safe tile | Positive sparkle |
| Pawn enters home lane | Rising playful flourish |
| Pawn reaches home | Happy victory jingle |
| Capture / kill | Comedic bonk, boing, zap or slide-whistle variation |
| Friendly capture | Light playful effect when enabled |
| Miss / no legal move | Gentle comic trombone or wobble; never harsh |
| Extra turn | Quick celebratory sting |
| Player turn | Short, friendly cue |
| Countdown / timeout | Tick/tock then soft alert |
| Winner | Distinct funny victory fanfare |
| Loser / match over | Good-natured comic sting; never insulting |
| Team win | Shared celebratory group sound |
| Reconnect / disconnect | Subtle connection cues |

Requirements:
- Include multiple variants for frequent events (dice, footsteps, capture) to avoid repetition.
- Sync audio to actual animation milestones; stop dice-roll loop exactly when dice settle.
- Avoid stacking identical effects. Prioritize important events and duck lower-priority effects.
- Settings: master volume, music volume, SFX volume, mute, and optional vibration toggle.
- Persist preferences locally and use sensible defaults.
- Include original/licensed audio assets only; document asset licenses.
- Provide captions/accessibility option for important cues and ensure gameplay remains understandable with audio muted.

## 4. Implementation sequence

### Phase A — Audit and foundations
- Audit existing scenes, game-state/rule code, local guest flow, web export, audio assets and current commits.
- Add service interfaces and versioned protocol without breaking offline/local play.
- Add automated rule tests before moving authoritative rules server-side.

### Phase B — Identity
- Implement guest session first.
- Add Google, Facebook, Microsoft, email/password and phone OTP.
- Implement verified account linking, recovery and profile migration.
- Test Android and browser flows independently; configure OAuth redirect URIs and provider secrets outside source control.

### Phase C — Online rooms and matches
- Implement private rooms, join codes, lobby, ready state and team selection.
- Implement quick matchmaking and server-authoritative turns/dice/moves.
- Add reconnect, timeout, disconnect and match-result handling.
- Add protocol versioning and basic abuse/rate limiting.

### Phase D — Audio and feedback
- Implement AudioManager and event-to-sound mapping.
- Add licensed/original funny sound library and randomized variants.
- Synchronize sounds with animation callbacks and add volume controls.
- Verify no sound spam, clipping, latency or browser autoplay failures.

### Phase E — Quality gates and release
- Test 2–4 players, guest-vs-registered, mixed login providers, private/public rooms, team play and both friendly-capture settings.
- Test network loss, latency, duplicate requests, reconnect, app background/foreground and browser refresh.
- Verify no client can forge dice, turns, moves or match results.
- Test Android phones/tablets and Chrome/Safari web builds.
- Keep offline/local play working when offline services are unavailable.
- Do not call the feature complete until automated tests and real-device multiplayer sessions pass.

## 5. Acceptance criteria

- A new player can enter as Guest and start a supported game without registration.
- A guest can link Google, Facebook, Microsoft, email or phone credentials without losing the guest profile/progress.
- All five sign-in methods work with secure token validation and clear error/retry handling.
- Players can create and join private rooms and enter public matchmaking.
- Match state stays consistent across clients; illegal or forged moves/dice are rejected by the server.
- A disconnected player can rejoin the same match when the reconnect window is active.
- Team selection is configurable and friendly capture can be enabled or disabled before start.
- Every listed gameplay action has a fitting funny sound, with synced timing and volume controls.
- Offline/local gameplay remains functional.
- No secrets, passwords or OTP values are committed to the repository.

## 6. Configuration and operations checklist

Before production, configure OAuth applications for Google, Facebook and Microsoft; allowed redirect URLs and app IDs; email delivery; SMS/OTP provider; identity backend; multiplayer backend and TLS domain. Store secrets in backend environment/secret management only. Add privacy disclosures for authentication, phone number processing, analytics and account deletion. Estimate monthly costs and set usage limits/alerts before enabling open public matchmaking.
