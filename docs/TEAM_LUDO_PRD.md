# Team Ludo — Product Requirements

## Status and release scope

This document defines the first offline implementation of 2v2 Team Ludo. The current branch is based on `claude/bots`. Online play remains future work; do not advertise online matchmaking as available.

## Game mode

- Add a dedicated **Team Play (2 vs 2)** mode for four seats.
- Team A and Team B each contain exactly two players.
- Allow custom team assignment before starting. Provide a random assignment shortcut.
- Validate exactly two players per team before enabling Start.
- Each player controls only their own four pawns.
- Turns continue clockwise using the existing seat order.
- A player whose four pawns have reached home remains in the turn order but has no movable pawns.
- A team wins when all eight pawns belonging to its two players reach home.
- Team mode is Ludo only. Do not include Snakes & Ladders in Team Play.
- Keep Classic individual Ludo unchanged.

## Friendly Kill setting

Show this setting on the Team Play setup screen before the match starts. It is immutable after the match begins and applies only to Team Play.

- **Enabled:** teammate pawns can be captured when the existing Ludo rules allow it.
- **Disabled:** teammate pawns are protected from capture. Opponent pawns remain capturable.
- Existing safe-square and other board protections always apply.
- Bots should account for team membership. When Friendly Kill is enabled, bots may capture a teammate only when the move is otherwise legal; they should prefer a useful alternative when one exists.
- Persist the selected value in match history.

## Setup and presentation

- Team assignment UI with player names, seat colours and Team A / Team B labels.
- Team badge and team colour cue on the match HUD.
- Team progress shows pawns home out of eight.
- Clear current-player indicator and teammate/opponent distinction.
- Team victory screen names both winning teammates and shows team completion.
- History records match type, team assignments, friendly-kill setting, ranking and winning team.

## Core architecture

- Extend `MatchConfig` with match type, team assignment and friendly-kill configuration.
- Keep team membership as match data, not inferred from display names or seat colours.
- Put capture protection and team victory checks in the rules/state layer, not in drawing code.
- Preserve existing turn-order and individual Classic rules.
- Persist the new metadata through `AppState.record_match`.
- Add unit tests for team validation, teammate capture on/off, opponent capture, safe squares, team victory, player completion and bot decisions.

## Future online readiness

Keep team data serializable and moves deterministic. A later online implementation must validate room membership, turn ownership, legal moves and team victory authoritatively on the server, and support reconnects and anti-cheat checks. This is an architectural constraint, not a deliverable of the offline release.

## Current implementation status\n\nThe first offline implementation is now present in the feature branch: Team Ludo is registered as a separate mode, setup allows custom 2+2 seat teams and a pre-game Friendly Kill toggle, the rules protect teammates when disabled, team victory waits for all eight pawns, and the match HUD/results/history include team information. Bot scoring penalizes optional teammate captures. This status is code-level only; Godot headless tests and Android device verification remain required.\n\n## Acceptance criteria

1. Classic mode regression tests continue to pass.
2. A four-player Team Play match cannot start without two players on each team.
3. Friendly Kill can be selected before Start and cannot be changed mid-match.
4. Teammate capture follows the selected setting; opponent capture and safe-square rules remain correct.
5. Team victory occurs only after all eight allied pawns reach home.
6. Bots respect team membership without violating the Friendly Kill setting.
7. Match history restores team assignments and the Friendly Kill selection.
8. The feature works offline and makes no online-play claims.
