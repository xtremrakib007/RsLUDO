class_name Rewards
extends RefCounted
## Coins, daily bonus, achievements, dice styles and weekly events.
## Plain data and pure functions; AppState keeps the player's progress.

## Coins for day 1..7 of a daily-bonus streak (then it starts over at day 1's amount).
const DAILY_COINS := [50, 75, 100, 125, 150, 200, 300]

## Coins for a finished match. Online amounts match the server (server/src/coins.js),
## which also counts them on your account for the leaderboard. Offline against bots
## gives half; pass and play, where any player could be you, gives a little to everyone.
const MATCH_COINS := {
	"online": {"win": 100, "second": 40, "third": 20, "played": 10, "team_win": 100, "team_loss": 10},
	"offline": {"win": 50, "second": 20, "third": 10, "played": 5, "team_win": 50, "team_loss": 5},
}
const SHARED_MATCH_COINS := 5

## stat: a counter from match_stats() (or "best_streak"); target: how many are needed.
const ACHIEVEMENTS := [
	{"id": "first_game", "title": "First Roll", "text": "Finish your first match", "stat": "games", "target": 1, "coins": 50},
	{"id": "first_win", "title": "Winner", "text": "Win a match", "stat": "wins", "target": 1, "coins": 100},
	{"id": "games_10", "title": "Regular", "text": "Finish 10 matches", "stat": "games", "target": 10, "coins": 150},
	{"id": "wins_10", "title": "Champion", "text": "Win 10 matches", "stat": "wins", "target": 10, "coins": 300},
	{"id": "classic_5", "title": "Classic Master", "text": "Win 5 Classic Ludo matches", "stat": "wins_classic", "target": 5, "coins": 200},
	{"id": "snl_5", "title": "Snake Charmer", "text": "Win 5 Snakes & Ladders matches", "stat": "wins_snakes_ladders", "target": 5, "coins": 200},
	{"id": "team_3", "title": "Team Player", "text": "Win 3 Team Up matches", "stat": "wins_team", "target": 3, "coins": 200},
	{"id": "online_1", "title": "Online Debut", "text": "Finish an online match", "stat": "games_online", "target": 1, "coins": 150},
	{"id": "online_5", "title": "Online Star", "text": "Win 5 online matches", "stat": "wins_online", "target": 5, "coins": 500},
	{"id": "streak_7", "title": "Loyal Player", "text": "Claim the daily bonus 7 days in a row", "stat": "best_streak", "target": 7, "coins": 300},
	{"id": "wins_50", "title": "Ludo Legend", "text": "Win 50 matches", "stat": "wins", "target": 50, "coins": 1000},
]

## Dice looks bought with coins. Colours are body and pips.
const DICE_STYLES := [
	{"id": "classic", "title": "Classic", "price": 0, "body": "f5f7ff", "pip": "28345f"},
	{"id": "gold", "title": "Gold", "price": 500, "body": "ffd65a", "pip": "5a3b00"},
	{"id": "ruby", "title": "Ruby", "price": 800, "body": "e0435a", "pip": "ffffff"},
	{"id": "emerald", "title": "Emerald", "price": 800, "body": "2fbf71", "pip": "ffffff"},
	{"id": "ocean", "title": "Ocean", "price": 800, "body": "2e86de", "pip": "ffffff"},
	{"id": "midnight", "title": "Midnight", "price": 1500, "body": "1d2140", "pip": "ffd65a"},
]

## How your pawns look, bought with coins. PawnToken draws each one; the shirt always
## keeps the seat's colour, so every pawn can still be told apart. Looks only.
const TOKENS := [
	{"id": "classic", "title": "Classic", "price": 0},
	{"id": "king", "title": "King", "title_f": "Queen", "price": 500},
	{"id": "ninja", "title": "Ninja", "price": 800},
	{"id": "wizard", "title": "Wizard", "price": 800},
	{"id": "hero", "title": "Hero", "price": 1000},
	{"id": "astronaut", "title": "Astronaut", "price": 1200},
	{"id": "panda", "title": "Panda", "price": 1500},
	{"id": "robot", "title": "Robot", "price": 2000},
]

## Board looks bought with coins. BoardTheme has each one's colours. Only you see yours.
const BOARD_THEMES := [
	{"id": "classic", "title": "Classic", "price": 0},
	{"id": "wood", "title": "Wood", "price": 600},
	{"id": "candy", "title": "Candy", "price": 1000},
	{"id": "ice", "title": "Ice", "price": 1000},
	{"id": "night", "title": "Night", "price": 1800},
	{"id": "festival", "title": "Festival", "price": 2500},
]

## One challenge runs each week (Monday to Sunday), in this order.
const EVENTS := [
	{"id": "classic_week", "title": "Classic Week", "text": "Win 3 Classic Ludo matches", "stat": "wins_classic", "target": 3, "coins": 300},
	{"id": "snake_rush", "title": "Snake Rush", "text": "Finish 5 Snakes & Ladders matches", "stat": "games_snakes_ladders", "target": 5, "coins": 300},
	{"id": "team_week", "title": "Team Week", "text": "Win 2 Team Up matches", "stat": "wins_team", "target": 2, "coins": 300},
	{"id": "online_week", "title": "Online Week", "text": "Finish 3 online matches", "stat": "games_online", "target": 3, "coins": 400},
	{"id": "marathon", "title": "Marathon", "text": "Finish 8 matches of any kind", "stat": "games", "target": 8, "coins": 350},
]

## What a weekly challenge can count, with its text for one and for several.
const EVENT_GOALS := {
	"games": ["Finish a match", "Finish %s matches of any kind"],
	"wins": ["Win a match", "Win %s matches"],
	"games_classic": ["Finish a Ludo match", "Finish %s Classic Ludo matches"],
	"wins_classic": ["Win a Ludo match", "Win %s Classic Ludo matches"],
	"games_snakes_ladders": ["Finish a Snakes & Ladders match", "Finish %s Snakes & Ladders matches"],
	"wins_snakes_ladders": ["Win a Snakes & Ladders match", "Win %s Snakes & Ladders matches"],
	"games_team": ["Finish a Team Up match", "Finish %s Team Up matches"],
	"wins_team": ["Win a Team Up match", "Win %s Team Up matches"],
	"games_online": ["Finish an online match", "Finish %s online matches"],
	"wins_online": ["Win an online match", "Win %s online matches"],
}

## For finishing the first-match lesson, once.
const TUTORIAL_COINS := 100

## Set by LiveSettings: challenges the admin made (week -> event), and the daily bonus.
static var live_events: Dictionary = {}
static var daily_table: Array = DAILY_COINS


static func goal_text(stat: String, target: int) -> String:
	return str(EVENT_GOALS[stat][0]) if target == 1 else str(EVENT_GOALS[stat][1]) % target


## Days since 1970-01-01 in the device's time zone.
static func today() -> int:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return floori((Time.get_unix_time_from_system() + bias * 60.0) / 86400.0)


## Week number for a day; weeks start on Monday (1970-01-01 was a Thursday).
static func week_of(day: int) -> int:
	return floori((day + 3) / 7.0)


## Days left in the week, counting today (1 on Sunday).
static func days_left_in_week(day: int) -> int:
	return 7 - posmod(day + 3, 7)


static func event_for_week(week: int) -> Dictionary:
	if live_events.has(week):
		return live_events[week]
	return EVENTS[posmod(week, EVENTS.size())]


## Streak after claiming today: consecutive days continue it, a gap restarts it.
static func next_streak(last_day: int, streak: int, day: int) -> int:
	return streak + 1 if day - last_day == 1 else 1


static func daily_coins(streak: int) -> int:
	return daily_table[posmod(maxi(streak, 1) - 1, daily_table.size())]


## Counters a finished match adds one to.
static func match_stats(mode_id: String, team_mode: bool, online: bool, won: bool) -> Array[String]:
	var keys: Array[String] = ["games", "games_" + mode_id]
	if team_mode:
		keys.append("games_team")
	if online:
		keys.append("games_online")
	if won:
		keys.append_array(["wins", "wins_" + mode_id] as Array[String])
		if team_mode:
			keys.append("wins_team")
		if online:
			keys.append("wins_online")
	return keys


## The token with this id, or Classic for one this version does not know.
static func token(token_id: String) -> Dictionary:
	for entry in TOKENS:
		if entry.id == token_id:
			return entry
	return TOKENS[0]


## A token worn by a male ("m") or female ("f") avatar, as PawnToken.look takes it.
static func look_with(token_id: String, avatar: String) -> String:
	return "%s_%s" % [token_id, avatar] if avatar in ["m", "f"] else token_id


## The token's name; a few differ for a female avatar.
static func token_title(token_id: String, avatar: String) -> String:
	var entry := token(token_id)
	return str(entry.get("title_f", entry.title) if avatar == "f" else entry.title)


## What the places win at a coin table where everyone pays `entry` (server/src/coins.js
## entryPrizes). With 3 or more players second place gets its entry back.
static func entry_prizes(entry: int, player_count: int) -> Dictionary:
	var second := entry if player_count >= 3 else 0
	return {"first": entry * player_count - second, "second": second}


static func dice_style(style_id: String) -> Dictionary:
	for style in DICE_STYLES:
		if style.id == style_id:
			return style
	return DICE_STYLES[0]


static func board_theme(theme_id: String) -> Dictionary:
	for entry in BOARD_THEMES:
		if entry.id == theme_id:
			return entry
	return BOARD_THEMES[0]


static func achievement(achievement_id: String) -> Dictionary:
	for entry in ACHIEVEMENTS:
		if entry.id == achievement_id:
			return entry
	return {}


## Coins a finished match adds to your purse. place: your finishing place (1 for
## 1st), used outside Team Up; won: your team won (Team Up); owner_clear: one known
## seat is yours (online, or one person against bots).
## with_bots: an online match where bots filled seats, which pays half.
static func match_coins(online: bool, place: int, team_mode: bool, won: bool, owner_clear: bool, with_bots: bool = false) -> int:
	if not owner_clear:
		return SHARED_MATCH_COINS
	var table: Dictionary = MATCH_COINS.online if online else MATCH_COINS.offline
	var amount := int(table.played)
	if team_mode:
		amount = int(table.team_win if won else table.team_loss)
	elif place == 1:
		amount = int(table.win)
	elif place == 2:
		amount = int(table.second)
	elif place == 3:
		amount = int(table.third)
	return floori(amount / 2.0) if online and with_bots else amount
