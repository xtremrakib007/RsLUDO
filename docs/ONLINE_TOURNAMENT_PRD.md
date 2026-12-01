# RsLUDO Online, Social, Tournaments & Facebook Live PRD

**Status:** Proposed Phase 6 implementation specification  
**Scope:** Google sign-in, email/password sign-in, Facebook sign-in, random matchmaking, private friend matches, tournaments, spectator mode, and official RsLUDO Facebook Page broadcasts.

## 1. Product goals

Turn RsLUDO from an offline pass-and-play game into a safe, reliable social Ludo platform. Preserve offline play: network outages or authentication failures must never break local games.

### Player-facing entry points
- **Play Online**: Quick Match (random players) and Play with Friends.
- **Tournaments**: Upcoming, registration open, live, completed, and my tournaments.
- **Watch Live**: current and scheduled tournament broadcasts.
- **Account**: profile, linked sign-in methods, friends, match history, privacy, blocked players.

## 2. Authentication and accounts

### Required sign-in methods
1. Google sign-in using the native Google identity flow and an ID token validated by the backend.
2. Email and password with email verification, password reset, rate limits, and secure password hashing on the backend.
3. Facebook Login using a Facebook access token validated by the backend.

### Account rules
- Create one canonical RsLUDO account ID; provider identities are linked to it.
- Guest play remains available. Guest progress can be linked to Google, email, or Facebook later without losing history.
- Provide account-linking and unlinking flows. Never silently create duplicate accounts when a provider email matches an existing account; require verified proof and explicit linking.
- Do not store provider passwords or long-lived provider secrets in the game client.
- Support session refresh, logout from this device, logout all devices, account deletion request, and privacy/data export.
- Use generic user-facing authentication errors; keep sensitive provider diagnostics in server logs only.

### Acceptance criteria
- Each provider can register and sign in to the same canonical account after linking.
- Invalid/expired tokens are rejected server-side.
- Email verification and password reset work end-to-end.
- Guest-to-account upgrade preserves profile, friends, and eligible match history.
- Authentication timeout/failure offers retry or offline play and never hangs the UI.

## 3. Random online matchmaking

### Player flow
1. Select Play Online → Quick Match.
2. Select mode (Classic Ludo initially), 2 or 4 players, and optional preferences.
3. Enter a matchmaking queue with visible searching/cancel states.
4. Server groups players by compatible mode, seats, region/latency, skill band (once enough ratings exist), and queue age.
5. Server creates an authoritative match and sends each player a reconnectable match ticket.
6. Players rejoin the same match after a short network interruption.

### Rules and integrity
- The server generates dice rolls, validates moves, handles captures, extra turns, timeouts, and final ranking. Clients send intents only.
- A player cannot choose or alter dice values, pawn positions, match results, tournament standings, or rewards.
- Use server-side turn timers, reconnect grace period, and documented timeout policy.
- Keep casual queue and tournament queue separate.
- Paid-entry and real-world prize tournaments are a separately compliance-gated feature. Do not enable them in production merely because the backend supports the fields; see the tournament compliance gate below.

### Acceptance criteria
- Cancelled queue never starts a match.
- A match cannot start with duplicate seats or an invalid player count.
- Reconnect resumes authoritative server state, not a locally cached guess.
- Match results are written once and are idempotent.
- Network failure shows reconnecting state and does not freeze the whole app.

## 4. Play with friends

- Add by unique RsLUDO player ID, username search (privacy controlled), invite link, or room code.
- Create private room with mode, player count, optional bot fill, and host controls.
- Invite through native share sheet; do not require contact-book access.
- Room host can start when the required seats are filled.
- Invitees see inviter, mode, seats, and expiry before accepting.
- Provide remove-from-room, leave room, block, and report.
- Do not expose email addresses or Facebook friend lists publicly.

## 5. Tournament system

### Tournament formats
- Phase 1: single-elimination bracket for 2- or 4-player Ludo matches.
- Later: round robin / league, Swiss, team tournaments (only after team mode is implemented and tested).
- Tournament formats and match sizes must be explicit. A 4-player Ludo game is one match; do not confuse its seats with a four-team bracket.

### Tournament lifecycle
Draft → Scheduled → Registration Open → Check-in → In Progress → Completed / Cancelled.

### Tournament ownership and creation
- Tournaments are created, scheduled, published, paused, cancelled, and finalized by authorized RsLUDO system administrators in the admin console.
- Players can browse, register, pay an approved entry fee (only where enabled), check in, compete, and view results. Players cannot create public prize tournaments.
- Admin roles: Super Admin (financial settings and final approval), Tournament Admin (create/manage events within assigned limits), Finance Admin (reconcile fees/refunds/prizes), Moderator (reports/disputes), Broadcaster (stream controls). Enforce least privilege and dual approval for high-value prize changes or payouts.

### Tournament configuration
- Name, description, cover art, organizer, ruleset, mode, format.
- Start time stored in UTC and displayed in each player's local time.
- Registration open/close time, capacity, eligibility, check-in window.
- Bracket seeding policy, match deadline, turn timeout, disconnect grace period.
- Spectator policy, broadcast enabled/disabled, published broadcast link.
- Entry fee amount/currency, tax/processing fee disclosure, payment deadline, prize pool source, prize breakdown by rank, sponsor contribution, platform/organizer fee if legally permitted, refund policy, payout method, payout deadline, and unclaimed-prize policy.
- Admin must publish the complete official rules and prize terms before registration opens. Lock financial terms once the first paid registration is accepted; any later change requires cancellation/refund and a new event.
- Clearly distinguish player-funded prize pool from sponsor-funded prizes. Do not imply the entire entry fee is awarded if fees, taxes, or costs are deducted.

### Paid entry and prize lifecycle (compliance-gated)
1. Admin creates a draft event and enters the event country/territory, official settlement currency, fee, accepted payment currencies, capacity, prize funding source, cash/physical/voucher prize breakdown by rank, dates, eligibility, and rules.
2. A second authorized admin reviews the event, compliance status, payout funding, and published terms before opening registration.
3. Player sees entry fee in the tournament currency and, if paying in another supported currency, the conversion quote, exchange-rate timestamp, all provider/tax fees, final payable amount, refund/no-show rules, cash and physical prize descriptions, delivery restrictions, eligibility, and event rules before confirming.
4. Payment is processed by an approved payment provider. The backend verifies signed payment webhooks and records an immutable transaction reference; never trust a client success screen.
5. Registration is confirmed only after server-side payment verification. Idempotency prevents duplicate charges/entries.
6. Keep collected funds and prize liabilities separately accounted for. Do not represent an in-game balance as a bank account or transferable wallet. Do not use player funds for operating expenses.
7. After server-verified results and dispute window close, Finance Admin approves cash payouts and fulfillment of physical/voucher prizes. Record recipient verification, payout/fulfillment provider reference, item or cash amount, currency/value, delivery or redemption status, timestamps, and audit trail. For physical prizes, record shipment tracking and proof of delivery where available.
8. If the tournament is cancelled, not run, or materially changed, apply the published refund policy and payment-provider reversal process. Reconcile partial refunds, failed payments, chargebacks, and unclaimed prizes.
9. Provide downloadable statements per tournament and currency: entries, original and converted payments, exchange-rate snapshots, provider charges, sponsor contributions, cash and non-cash prize liabilities, cash payouts, prize fulfillment, refunds, chargebacks, and net balance. Never combine different currencies without an explicit conversion and rate record.

### Compliance gate — must pass before enabling real-money tournaments
- **Malaysia legal review:** Obtain written advice from Malaysian counsel on whether paid entry to a Ludo tournament with cash or money's-worth prizes is lawful, and whether any permit, licence, age restriction, tax, consumer, payment-services, or other obligations apply. Ludo uses dice (chance) together with player decisions (skill); do not assume that calling it an esports skill contest automatically removes gaming-law risk.
- **Google Play distribution:** Google's current Real-Money Gambling, Games, and Contests policy says it does not allow other game apps to accept money (including purchased in-app items) for an opportunity to win real-world monetary or physical prizes, except narrowly specified programs/pilots. It also treats calls to action and tournament payment/winnings management as prohibited examples. Therefore, do **not** expose paid-entry/cash-prize registration, payment, prize wallet, or payout flows in the Google Play build unless Google confirms in writing that the exact product and territory qualify and approves the app. A legal opinion alone does not override Google Play policy.
- **Territory controls:** Paid tournaments default OFF globally. Enable only per country/region after written legal approval, payment-provider approval, platform distribution approval, and documented admin sign-off. Enforce server-side country eligibility and age checks; do not rely on hiding UI.
- **Payment and custody:** Use a payment provider that explicitly approves this business model and territory. Obtain advice on whether collecting, holding, splitting, or paying out participant funds requires additional authorization. Do not build an internal cash wallet, peer-to-peer transfer, or pooled-funds custody system before that review.
- **Fairness and integrity:** Server-authoritative dice/moves, anti-cheat monitoring, published seeding and tie-break rules, independent result audit, appeal window, and payout only after results are final.
- **Transparency:** Display full entry fee, tournament currency, any conversion quote and exchange-rate timestamp, taxes/fees, cash amounts, physical prize descriptions/values, number of winners, sponsor contribution, refund conditions, delivery/shipping conditions, payout/fulfillment timing, eligibility, and dispute process before payment. No hidden deductions or guaranteed prize claims without funded reserves. Physical prizes must be procured/available or backed by a documented fulfillment commitment before registration opens.
- **Launch-safe default:** Support admin-created free-entry tournaments first. Paid entry and money/value prizes remain disabled until every compliance gate is passed. Sponsor-funded non-cash recognition can be considered separately, subject to local law and platform policy.

### Player flow
- Browse and filter tournaments.
- View rules, schedule, slots, participants, and bracket.
- Register / withdraw before lock.
- Check in before match.
- Receive match assignment and notifications.
- Play server-authoritative match.
- Results automatically advance bracket.
- View final standings, match history, and replay/event timeline where supported.

### Admin / organizer console
- Create, edit, schedule, cancel, and publish tournaments.
- Configure capacity, rules, check-in, and moderation.
- View participants, check-in status, bracket, match health, and audit log.
- Resolve disputes only through audited admin actions; never edit raw client-submitted scores.
- Roles: owner, tournament admin, moderator, broadcaster (least privilege).

### Acceptance criteria
- Only authorized system administrators can create and publish official tournaments.
- A player cannot register twice or enter after registration closes.
- Paid registration is disabled by default and fails closed when country, age, platform, payment-provider, or legal approval is missing or expired.
- A player cannot be marked registered until the server verifies payment; duplicate webhook deliveries cannot create duplicate entries.
- Prize amounts, prize type (cash/physical/voucher), funding source, official tournament currency, and accepted payment currencies are locked at registration opening; changes trigger the published cancellation/refund workflow.
- Each tournament ledger is denominated in one official currency; cross-currency payment quotes and settlement records retain immutable exchange-rate and fee snapshots.
- Physical prizes have documented stock/funding, delivery territory, shipping terms, and fulfillment tracking; vouchers include redemption restrictions and expiry.
- Financial reports reconcile separately by currency and never add unlike currencies without a recorded conversion.
- Bracket advancement uses verified server match results only.
- Prize payout requires final results, closed dispute window, finance approval, and a recorded payout-provider reference.
- Every admin, payment, refund, and payout action is audit logged.
- Tournament state and financial ledger survive server restart and are reconciled against provider reports.
- Cancellation, no-show, chargeback, and refund policies are visible before registration.

## 6. Spectator mode and official Facebook Live

### In-game spectators
- Spectators subscribe to a read-only match event stream.
- Spectators cannot send game actions or affect dice, turns, or results.
- Show match title, players' public display names/avatars, score/status, and live/spectator count.
- Add a delay option for competitive integrity; tournament organizers choose the delay.
- Apply player privacy settings and moderation to chat. Chat can be disabled for broadcasts.

### RsLUDO official Facebook Page broadcast
**Preferred design:** broadcast from a server-side tournament observer/compositor, not by asking a player to stream their phone screen. The observer renders the authoritative match state into a broadcast scene (board, player names, bracket/tournament branding, match number, and optional commentator audio), then sends RTMPS to Meta's Live Video API.

Backend workflow:
1. Authorized RsLUDO Page admin connects the official Page through Facebook Login and explicitly grants the required Page permissions.
2. Store Page access credentials encrypted server-side only; never ship them in the APK or expose stream keys to clients.
3. Tournament admin schedules a broadcast and selects the featured match/scene.
4. Backend creates a Page Live Video through Meta Graph API, receives secure ingest details, and passes the stream destination to the protected broadcast worker.
5. Broadcast worker publishes a preview; authorized operator confirms Go Live.
6. Display the official Facebook watch URL inside tournament details and spectator screen.
7. On completion, stop ingest, mark broadcast ended, save the video URL/metadata, and update tournament archive.
8. Record API errors and provide manual fallback to OBS/RTMPS if Meta API access is unavailable.

### Meta prerequisites / constraints
- Meta Live Video API access and Page publishing permissions must be configured and approved for the app's use case. Page publishing requires the relevant Page permissions, including `pages_show_list`, `pages_read_engagement`, and `pages_manage_posts`, plus the Live Video API feature.
- Meta's current Page Live Video documentation states the Facebook account must be at least 60 days old and the Page/professional profile must have at least 100 followers to go live.
- Meta may change eligibility, review, and API policies; verify requirements in the Meta developer dashboard before launch.
- Only a Page admin with appropriate Page task access may connect the official Page. Do not request broad permissions unrelated to the broadcast.
- A manual OBS/RTMPS fallback is required so a Meta API outage does not stop a tournament.
- Do not promise automatic broadcasting until Meta app review and end-to-end Page testing pass.

### Acceptance criteria
- Only authorized broadcaster/admin roles can start or stop official broadcasts.
- Stream key and Page token never appear in client logs, crash reports, or API responses to players.
- Broadcast can be previewed before going live and stopped safely.
- If broadcast fails, match continues normally and a fallback link/workflow is shown.
- Watch link is visible to players and spectators; finished broadcast is archived on the tournament page.

## 7. Recommended architecture

### Game backend
Use **Nakama self-hosted** as the first backend candidate for account identity, email/social authentication, friends, parties, matchmaking, realtime sockets, tournament metadata, leaderboards, and presence. Implement authoritative Ludo rules in server runtime code; relayed client-to-client gameplay is not acceptable for ranked/tournament matches.

### Supporting services
- PostgreSQL managed or self-hosted for durable tournament, match, audit, and broadcast metadata (Nakama storage can hold appropriate user data; transactional tournament records need explicit consistency design).
- Redis only if measured queue/cache scaling requires it; do not add it by default.
- A separate broadcast worker/compositor for server-side rendering and RTMPS ingest.
- Small admin web console with role-based access and audit trail.
- HTTPS/WSS only; secrets in server secret manager/environment, never in Git or client app.

### Reliability and performance
- Use bounded reconnect attempts, request timeouts, exponential backoff with jitter, and cancellation.
- Never block the Godot main thread on network requests.
- Keep local game simulation responsive while async auth/queue requests run.
- Heartbeats and reconnect tokens; idempotency keys for match/tournament commands.
- Rate-limit login, room creation, invites, chat, reports, and tournament registration.
- Metrics: matchmaking wait time, reconnect rate, match completion, server tick lag, auth errors, broadcast health, and cost per concurrent player.

## 8. Delivery phases

1. **Backend foundation:** deploy staging Nakama, TLS, database backups, environments, health monitoring, secret management.
2. **Identity:** Google, email/password, Facebook, account linking, guest upgrade, profile, logout/recovery.
3. **Casual online:** authoritative Classic Ludo, quick matchmaking, private rooms, reconnect/timeouts, match history.
4. **Social:** friend requests, invites, block/report, presence, notifications.
5. **Tournaments:** admin console, registration/check-in, brackets, results, spectator mode.
6. **Broadcasting:** official Page connection, Meta review, server-side observer/compositor, preview/go-live/stop/archive, OBS fallback.
7. **Launch hardening:** load/abuse tests, privacy policy, account deletion, support/moderation process, staged rollout.

Do not start with tournaments or live broadcasting before authoritative matches, reconnects, and identity are stable.

## 9. Required owner inputs before production credentials / deployment

- Confirm backend hosting provider and monthly budget.
- Supply Google OAuth / Android package signing configuration through secure setup, not chat or Git.
- Create Meta developer app and confirm the official Facebook Page admin who will authorize it.
- Confirm the official Page name and whether tournament streams should be public by default.
- Confirm tournament formats, supported launch countries, approved currencies per country, payment/payout providers, and physical-prize fulfillment territories. The product requirement is both cash and physical/voucher prizes, with multi-currency support; paid tournaments remain disabled until legal, Google Play, and payment-provider approvals are documented.
- Confirm whether to launch Classic Ludo first and defer Snakes & Ladders online.
