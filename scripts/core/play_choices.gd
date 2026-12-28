class_name PlayChoices
extends RefCounted
## What the play-mode picker offers for each way to play, and what START does.
## Kept free of UI so it can be tested on its own.

## Random players online, a private room with friends, or on this device.
const ONLINE := "online"
const FRIENDS := "friends"
const OFFLINE := "offline"

const CLASSIC := "classic"
const QUICK := "quick"
const KILL := "kill"
const SNAKE := "snakes_ladders"

const COUNTS := [2, 3, 4, 5, 6]
const CODE_LENGTH := 8

const VARIATION_TITLES := {CLASSIC: "CLASSIC", QUICK: "QUICK", KILL: "1 KILL WIN", SNAKE: "SNAKE LUDO"}
const VARIATION_NOTES := {
	CLASSIC: "The full race: 4 pawns each, first home wins.",
	QUICK: "2 pawns each, both start on the board. First to bring both home wins.",
	KILL: "The first player to capture a pawn wins. Stars are safe!",
	SNAKE: "Climb the ladders, dodge the snakes, first to 100 wins.",
}


## The variations a way of playing offers. Quick is played online only.
static func variations(kind: String) -> Array:
	return [CLASSIC, KILL, SNAKE] if kind == OFFLINE else [CLASSIC, QUICK, KILL, SNAKE]


## How many players a game can have: Snake Ludo stops at four.
static func counts(variation: String) -> Array:
	return MatchConfig.SUPPORTED_PLAYER_COUNTS if variation == SNAKE else COUNTS


## Six players on the longer track need over three times as many rolls as four, so
## Classic says so; Quick with six takes about as long as Classic with four.
static func is_long(variation: String, count: int) -> bool:
	return variation == CLASSIC and count > 4


## The line under the picked game.
static func note(kind: String, variation: String, count: int) -> String:
	if is_long(variation, count):
		return "4 pawns each on the big board. This is a long match! Pick 1 KILL WIN%s for a shorter one." % (" or QUICK" if QUICK in variations(kind) else "")
	return VARIATION_NOTES[variation]


## Team Up (2 vs 2 partners) is Classic with four players.
static func team_allowed(variation: String, count: int) -> bool:
	return variation == CLASSIC and count == 4


## Coin entries are for matches against random players, everyone for themselves.
static func entry_allowed(kind: String, team: bool) -> bool:
	return kind == ONLINE and not team


static func title(kind: String, count: int) -> String:
	match kind:
		FRIENDS:
			return "PLAY WITH FRIENDS"
		OFFLINE:
			return "PASS & PLAY"
	return "%d PLAYERS ONLINE" % count


static func subtitle(kind: String) -> String:
	match kind:
		FRIENDS:
			return "A private room. Friends join with its code or your invite link."
		OFFLINE:
			return "Play on this phone with friends, or add computer players in the lobby."
	return "Play against random players. If nobody joins in time, bots take the empty seats."


static func start_label(kind: String) -> String:
	match kind:
		FRIENDS:
			return "CREATE ROOM"
		OFFLINE:
			return "CONTINUE"
	return "PLAY"


## What START does. Online kinds return the action the online screen runs:
## {"kind": "quick" | "room", "count", "team", "quick_game"}; offline returns
## {"kind": "offline", "mode", "count", "team"}. 1 Kill Win adds "kill_game": true to either, online Snake Ludo adds "snakes_game": true,
## and a coin table adds "entry".
static func start_action(kind: String, variation: String, count: int, team: bool, entry: int = 0) -> Dictionary:
	if not variation in variations(kind):
		variation = CLASSIC
	if not count in counts(variation):
		count = 4
	team = team and team_allowed(variation, count)
	if kind == OFFLINE:
		var offline := {"kind": "offline", "mode": SnakesLaddersMode.ID if variation == SNAKE else ClassicMode.ID, "count": count, "team": team}
		if variation == KILL:
			offline["kill_game"] = true
		return offline
	var action := {"kind": "room" if kind == FRIENDS else "quick", "count": count, "team": team, "quick_game": variation == QUICK}
	if variation == KILL:
		action["kill_game"] = true
	elif variation == SNAKE:
		action["snakes_game"] = true
	if entry > 0 and entry_allowed(kind, team):
		action["entry"] = entry
	return action


## How the picker reopens for the match being set up on this phone (Back from the lobby).
static func offline_setup(config: MatchConfig) -> Dictionary:
	if config == null:
		return {"kind": OFFLINE, "count": 4}
	return {"kind": OFFLINE, "count": config.player_count(), "variation": SNAKE if config.mode_id == SnakesLaddersMode.ID else (KILL if config.rules.first_capture_wins else CLASSIC), "team": config.team_mode}


## Room and team codes are 8 letters or numbers. Returns the cleaned code, or "" when it isn't one.
static func clean_code(text: String) -> String:
	var code := text.strip_edges().to_upper()
	if code.length() != CODE_LENGTH:
		return ""
	for i in code.length():
		var ch := code.unicode_at(i)
		var is_letter := ch >= 65 and ch <= 90
		var is_digit := ch >= 48 and ch <= 57
		if not (is_letter or is_digit):
			return ""
	return code
