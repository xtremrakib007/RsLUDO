class_name Missions
extends RefCounted
## Three small goals for each day. Plain data and pure functions; AppState keeps the
## player's progress. Everyone gets the same three on the same day.

## One mission comes from each group: an easy one, one about the board, a harder one.
## stat: a counter from Rewards.match_stats(), or "captures" / "pawns_home".
const GROUPS := [
	[
		{"id": "play_2", "text": "Finish 2 matches", "stat": "games", "target": 2, "coins": 40},
		{"id": "snake_1", "text": "Finish a Snakes & Ladders match", "stat": "games_snakes_ladders", "target": 1, "coins": 40},
		{"id": "ludo_1", "text": "Finish a Ludo match", "stat": "games_classic", "target": 1, "coins": 30},
	],
	[
		{"id": "capture_2", "text": "Capture 2 pawns", "stat": "captures", "target": 2, "coins": 50},
		{"id": "home_4", "text": "Bring 4 pawns home", "stat": "pawns_home", "target": 4, "coins": 50},
		{"id": "capture_4", "text": "Capture 4 pawns", "stat": "captures", "target": 4, "coins": 70},
		{"id": "home_2", "text": "Bring 2 pawns home", "stat": "pawns_home", "target": 2, "coins": 40},
	],
	[
		{"id": "win_1", "text": "Win a match", "stat": "wins", "target": 1, "coins": 60},
		{"id": "online_1", "text": "Finish an online match", "stat": "games_online", "target": 1, "coins": 60},
		{"id": "play_4", "text": "Finish 4 matches", "stat": "games", "target": 4, "coins": 80},
		{"id": "win_ludo", "text": "Win a Ludo match", "stat": "wins_classic", "target": 1, "coins": 60},
		{"id": "team_1", "text": "Finish a Team Up match", "stat": "games_team", "target": 1, "coins": 60},
	],
]
## Extra coins for doing all three.
const ALL_DONE_COINS := 100

## Set by LiveSettings: mission coins are multiplied by this.
static var factor := 1


static func for_day(day: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for group in GROUPS:
		var mission: Dictionary = group[posmod(day, group.size())].duplicate()
		mission.coins = int(mission.coins) * factor
		out.append(mission)
	return out


static func find(day: int, id: String) -> Dictionary:
	for mission in for_day(day):
		if mission.id == id:
			return mission
	return {}
