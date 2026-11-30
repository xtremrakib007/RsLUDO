# Premium Board, Dice, Pawn and Audio Polish

## Product direction

Use a colourful, polished 2.5D tabletop style. Prioritise legibility and responsive input on Android portrait screens over expensive full-3D rendering. Keep all gameplay outcomes in the existing rules/state layer; presentation must never alter dice results, legal moves or turn order.

## Work already applied on this branch

- Board renderer: added a fine inset board rim, subtle cell bevel/highlight treatment, safe-square shadowing and a small centre medallion.
- Audio synthesis: refined the dice roll and landing layers, softened pawn step feedback, made capture impact more playful, and brightened the pawn-home chime.
- Existing `PawnToken` already draws animated character-style pawns with idle motion, walk cycle, shadows, highlights, squash and capture reactions. Preserve this system and polish it rather than replacing it with static tokens.

## Dice experience

- Give the dice a clearly readable face and a satisfying short roll/settle animation.
- Add slight rotation, bounce and squash on landing; keep the animation short and interrupt-safe.
- Play the improved `dice` sound while rolling and `dice_land` only when the result settles.
- Disable repeated roll input during the animation.
- The result must come from the existing random/rules API. Never derive the result from animation frames or visual dice orientation.
- Add subtle emphasis for a six without obscuring the number.

## Board

- Keep safe squares, starts, home lanes and active seat colours instantly recognisable.
- Use restrained bevels, inset highlights, a clear outer frame and a central focal detail.
- Avoid gradients or particle effects that reduce contrast or make the board difficult to read.
- Ensure board geometry and hit-testing remain unchanged.

## Pawns

- Retain the existing character pawn artwork and walk/idle/capture pose system.
- Improve perceived depth with consistent shadow, rim highlight and a restrained selected-pawn pulse.
- Keep stacked pawns individually tappable and visually separated.
- Preserve reduced-motion compatibility and avoid continuous high-cost redraw effects when the board is idle.

## Sound effects

- Keep sounds short, friendly and non-fatiguing.
- Dice: textured roll plus distinct landing click/thump.
- Movement: soft wooden/plastic tap, not a loud sound on every rapid hop.
- Capture: playful rounded impact; no harsh weapon-like sound.
- Safe-square confirmation: subtle positive cue.
- Pawn home: short ascending chime.
- Victory: clear celebratory sting, with a separate team-win variant when Team Play lands.
- Retain existing per-group volume settings and master mute. Add separate music control only when a music player is implemented.
- All sounds must be original procedural synthesis or properly licensed assets.

## Settings and accessibility

- Sound effects master on/off and existing group volume controls.
- Music on/off and volume only when background music exists.
- Vibration on/off as a separate setting.
- Respect Android audio focus and pause/resume behaviour.
- Provide reduced-motion mode for dice/pawn animations.
- Test readability and touch targets on small Android screens.

## Performance and validation

- Keep the board and pawns lightweight on Godot 4 GL Compatibility renderer.
- Avoid loading large audio assets or creating unbounded audio players.
- Test rapid dice taps, pause/resume during animation, capture sequences, pawn stacking and screen resizing.
- Run the project's headless suite:
  ```sh
  godot --headless --path . --import
  godot --headless --path . res://tests/test_runner.tscn
  ```
- Verify the Android debug APK on a real device before merging.
