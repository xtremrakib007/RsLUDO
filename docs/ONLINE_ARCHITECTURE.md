# Online and social features (Phase 6)

The current game keeps offline play available. A first online Classic Ludo implementation is now under development: the repository includes a Node.js authoritative room server, Godot WebSocket client, private-room lobby, 2/4-player quick match, and server-driven Classic Ludo events. Production deployment and full release hardening are still required. The detailed product requirements and delivery phases are in [ONLINE_TOURNAMENT_PRD.md](ONLINE_TOURNAMENT_PRD.md).

## Agreed product requirements

- Sign in with Google, email/password, or Facebook.
- Keep guest play and allow guest progress to be linked to a permanent account.
- Random-player online matchmaking.
- Private rooms and invitations to play with friends.
- Server-authoritative online Ludo: server rolls dice, validates moves, applies captures, handles timeouts, and decides results.
- Reconnection to the same match after temporary network loss.
- Durable match history and player profiles.
- System-admin-created tournaments, registration, check-in, brackets, verified results, spectator mode, and admin tools.
- Both cash and physical/non-cash prizes (including vouchers/gift cards), configurable per winning position.
- Multi-currency support with country-approved currency/payment configurations; each tournament has one official settlement currency, with explicit conversion quotes and immutable FX snapshots for players paying in another supported currency.
- Verified payments, transparent prize breakdowns, refunds, physical-prize fulfillment/shipping tracking, finance approval, payout records, per-currency ledgers, and audit logs.
- Tournament livestreams to the official RsLUDO Facebook Page, with an OBS/RTMPS fallback.

## Non-negotiables

- **Server-authoritative.** Never trust clients for dice rolls, moves, rankings, tournament results, or rewards.
- **Offline remains available.** Network or login failure must not block local games.
- **No secrets in the client or repository.** OAuth secrets, Page access tokens, and stream keys stay server-side.
- **Paid tournaments are disabled by default.** Malaysia legal review, Google Play policy approval for the exact product/territory, payment-provider approval, age/location controls, and written admin sign-off are mandatory before enabling entry fees or money/value prizes. Launch free-entry tournaments first.
- **Privacy and safety.** Friend discovery is opt-in; provide block/report tools, moderation, account deletion, and audited organizer actions.
- **Non-blocking networking.** Async requests, bounded retries, cancellation, reconnect handling, and timeouts; never stall the Godot main thread.

## Recommended backend direction

Use self-hosted **Nakama** as the first candidate for identity, social graph, realtime sockets, matchmaking, parties, and tournament primitives. Add custom authoritative match runtime code for Ludo. Durable tournament records, audit history, and broadcast metadata need a transactional persistence design. A separate server-side observer/compositor should create tournament broadcasts and send RTMPS to Meta.

This is a recommendation for implementation, not a deployed backend. Hosting, monthly budget, and credentials must be approved and configured before production rollout. See the paid-entry/prize compliance gate in [ONLINE_TOURNAMENT_PRD.md](ONLINE_TOURNAMENT_PRD.md).

## Facebook Live constraints

The official Page broadcast is a separate integration from Facebook Login. It requires Meta Live Video API access, the Page's explicit authorization, the applicable Page publishing permissions, and a secure server-side broadcaster. Meta's Page Live Video documentation currently specifies a 60-day-old Facebook account and at least 100 Page followers for going live. Verify current requirements in Meta's developer dashboard before launch. Use OBS/RTMPS as a fallback.

## Current online implementation boundary

The implementation lives in `server/` and `scripts/net/online_service.gd`. It supports guest play with reconnect tokens, email/password and Google accounts with persistent sessions and stats, players-online presence with room invites, private room codes, quick match, rematch, server-generated dice, server-side Classic Ludo validation, turn timers, disconnect/idle forfeits, match history, a leaderboard, and free-entry single-elimination tournaments (automatic Quick Cups plus admin-scheduled cups). Rooms and matches in progress are saved on the server and continue after a restart or redeploy. Signed-in players' unfinished offline matches and stats are saved to their account (cloud save) and continue on any device; everyone's offline match is also saved on the device and offered as **Continue** on the home screen. See `server/README.md` for the protocol and policies.

Google sign-in goes through Firebase Authentication (project `report-95401783`); Facebook, Microsoft and phone can be turned on in Firebase without code changes (see `server/README.md`). Players in an online match can text chat, send quick emoji reactions and talk by voice (live, heard from the start of the match, relayed through the server; see `server/README.md`). Not included yet, password reset email, paid entry or prizes, spectators, Snakes & Ladders online, and multi-instance storage. The live server runs on Cloudflare at `wss://rsludo-online.xtremrakib.workers.dev`; that address is built into the app in `project.godot` (`rsludo/online/server_url`), and the `RSLUDO_SERVER_URL` repository variable overrides it at build time. Google sign-in also needs `rsludo-online.xtremrakib.workers.dev` in Firebase Authentication's authorized domains.

## Voice sound

`VoiceChat` cuts the microphone into 80 ms pieces, sends them only while the player talks, and decides when a late voice waits, hurries or drops a pause. The sound itself goes through a `VoiceDevice`:

- **Browser** (`scripts/net/web_voice_device.gd`): Web Audio, with the browser's echo and noise removal. The web build runs on one thread, so the engine's own sound stops whenever a frame is slow; on a slowed-down browser up to a fifth of the speech was missing. The browser's sound thread does not depend on the game. Browsers without AudioWorklet use a simpler recorder.
- **Android** (`addons/rsludo_ads/android`, `RsLudoVoice`): the call microphone with the phone's echo, noise and loudness control, and a mixer on a thread of its own. While the microphone is on and no headset is connected the phone is in hands-free call mode; it goes back when the microphone is turned off or the app goes to the background.
- **Otherwise**: the engine's microphone (`VoiceMic`) and generators, as before.

What is sent has not changed, so old and new apps hear each other.
