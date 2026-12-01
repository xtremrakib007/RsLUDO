# Online and social features (Phase 6)

The current game is offline-first. Online play, social accounts, tournaments, and Facebook Live are not implemented yet. The detailed product requirements and delivery phases are in [ONLINE_TOURNAMENT_PRD.md](ONLINE_TOURNAMENT_PRD.md).

## Agreed product requirements

- Sign in with Google, email/password, or Facebook.
- Keep guest play and allow guest progress to be linked to a permanent account.
- Random-player online matchmaking.
- Private rooms and invitations to play with friends.
- Server-authoritative online Ludo: server rolls dice, validates moves, applies captures, handles timeouts, and decides results.
- Reconnection to the same match after temporary network loss.
- Durable match history and player profiles.
- Tournament discovery, registration, check-in, brackets, verified results, spectator mode, and organizer tools.
- Tournament livestreams to the official RsLUDO Facebook Page, with an OBS/RTMPS fallback.

## Non-negotiables

- **Server-authoritative.** Never trust clients for dice rolls, moves, rankings, tournament results, or rewards.
- **Offline remains available.** Network or login failure must not block local games.
- **No secrets in the client or repository.** OAuth secrets, Page access tokens, and stream keys stay server-side.
- **No real-money betting or gambling.** Launch tournaments as free-entry, with non-monetary recognition only.
- **Privacy and safety.** Friend discovery is opt-in; provide block/report tools, moderation, account deletion, and audited organizer actions.
- **Non-blocking networking.** Async requests, bounded retries, cancellation, reconnect handling, and timeouts; never stall the Godot main thread.

## Recommended backend direction

Use self-hosted **Nakama** as the first candidate for identity, social graph, realtime sockets, matchmaking, parties, and tournament primitives. Add custom authoritative match runtime code for Ludo. Durable tournament records, audit history, and broadcast metadata need a transactional persistence design. A separate server-side observer/compositor should create tournament broadcasts and send RTMPS to Meta.

This is a recommendation for implementation, not a deployed backend. Hosting, monthly budget, and credentials must be approved and configured before production rollout.

## Facebook Live constraints

The official Page broadcast is a separate integration from Facebook Login. It requires Meta Live Video API access, the Page's explicit authorization, the applicable Page publishing permissions, and a secure server-side broadcaster. Meta's Page Live Video documentation currently specifies a 60-day-old Facebook account and at least 100 Page followers for going live. Verify current requirements in Meta's developer dashboard before launch. Use OBS/RTMPS as a fallback.

## Why online_service is currently a stub

`scripts/net/online_service.gd` deliberately reports online unavailable. It must only be changed to report availability when the real backend connection, authentication, authoritative match flow, and reconnect handling are deployed and tested. Do not enable fake online buttons.

