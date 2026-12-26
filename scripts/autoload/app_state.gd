extends Node
## Session state shared between screens. No game rules live here.

## A saved game or the stats changed: "match" or "profile". OnlineService copies
## them to the signed-in account on the server.
signal progress_saved(slot: String)
## You picked another token for your pawns.
signal token_changed
## Coins or shop designs changed (a purchase, a design bought or put on, or the account's wallet arrived).
signal wallet_changed

const PROFILE_PATH := "user://profile.cfg"
const SAVED_MATCH_PATH := "user://saved_match.json"
## Exists while an offline match is on screen. Leaving the board normally removes it,
## so finding it at start-up means the app was closed or the page reloaded mid-game.
const MATCH_OPEN_PATH := "user://match_open.flag"
const BOOKED_MOVES_KEPT := 50
const HISTORY_LIMIT := 30

## Local guest name; empty until the player chooses "Play as Guest".
var guest_name: String = ""
var avatar_seat: int = 0
var games_played: int = 0
var games_won: int = 0
var match_history: Array[Dictionary] = []
## Mode chosen on the home screen, used by the player-count screen.
var pending_mode_id: String = ClassicMode.ID
## True when the player-count screen should open with Team Up (2 vs 2) already on.
var pending_team_mode: bool = false
## How the play-mode picker opens: {"kind": PlayChoices.ONLINE / FRIENDS / OFFLINE, "count": 2-4}.
var pending_play: Dictionary = {}
## An online action for the online screen to run once connected (see PlayChoices.start_action),
## or {"kind": "party"} / {"kind": "join", "code": ...}.
var pending_online_action: Dictionary = {}
## Match being set up or played.
var match_config: MatchConfig = null
## Seats in finishing order for the last finished match (result screen).
var last_ranking: Array[int] = []
## Set by the board when the last match was played online (and in which tournament).
var last_match_online: bool = false
var last_match_tournament_id: String = ""
## Unfinished offline match (MatchSave data), or {"cleared": true, "saved_at": ...}
## once it ended, so an older copy on the server does not bring it back.
var saved_match: Dictionary = {}
## Saved match the next game screen continues from; consumed by the board.
var resume_match: Dictionary = {}
## Unix time of the last change to the stats and history (for syncing with the server).
var profile_saved_at: float = 0.0
## Set when the board finishes a match; cleared once the result is counted (counted once).
var last_match_pending: bool = false
## Coins the last counted match added (shown on the result screen).
var last_match_coins: int = 0
## The daily bonus popup is offered once per app start.
var daily_prompt_shown: bool = false

## Rewards (see Rewards): coins, match counters, daily bonus, achievements, dice, weekly event.
var coins: int = 0
var stats: Dictionary = {}
var daily_last_day: int = -1
var daily_streak: int = 0
var claimed_achievements: Array = []
var owned_dice: Array = ["classic"]
var dice_style: String = "classic"
var owned_boards: Array = ["classic"]
var board_theme: String = "classic"
## Tokens you own and the one your pawns wear (see Rewards.TOKENS).
var owned_tokens: Array = ["classic"]
var token_look: String = "classic"
## Coin-table entries and prizes already booked, by id, newest last (see book_coin_moves).
var booked_moves: Array = []
## Coins bought through Google Play. They are kept on the server with the signed-in
## account (OnlineService fills this in) and counted apart from the coins above,
## which are earned by playing. 0 for guests.
var bought_coins: int = 0
var event_week: int = -1
var event_progress: int = 0
var event_claimed: bool = false
## Daily missions (Missions): the day they belong to, stat -> count, claimed ids.
var mission_day: int = -1
var mission_counts: Dictionary = {}
var missions_claimed: Array = []
## Your captures and pawns brought home in the match on screen; they count when it ends.
var match_counts: Dictionary = {}


## True when the last session stopped in the middle of an offline match.
var interrupted_match: bool = false


func _ready() -> void:
	_load_profile()
	_load_saved_match()
	interrupted_match = FileAccess.file_exists(MATCH_OPEN_PATH)


# --- Saved offline match --------------------------------------------------

func has_saved_match() -> bool:
	return MatchSave.is_valid(saved_match)


## Called by the board after every turn of an offline match.
func save_match(data: Dictionary) -> void:
	saved_match = data
	_write_saved_match()
	progress_saved.emit("match")


## Called when an offline match ends: it can no longer be continued.
func clear_saved_match() -> void:
	if saved_match.get("cleared", false) or saved_match.is_empty():
		return
	saved_match = {"cleared": true, "saved_at": Time.get_unix_time_from_system()}
	_write_saved_match()
	progress_saved.emit("match")


## Marks an offline match as on screen (true) or left normally (false).
func set_match_open(open: bool) -> void:
	if open:
		var file := FileAccess.open(MATCH_OPEN_PATH, FileAccess.WRITE)
		if file != null:
			file.store_string("1")
	elif FileAccess.file_exists(MATCH_OPEN_PATH):
		DirAccess.remove_absolute(MATCH_OPEN_PATH)
	interrupted_match = false


## After a reload or restart in the middle of a match, opens that match again
## where it was saved. Returns true when it did.
func resume_interrupted_match() -> bool:
	var interrupted := interrupted_match
	interrupted_match = false
	return interrupted and continue_saved_match()


## Opens the saved match on its board. Returns false when there is nothing to continue.
func continue_saved_match() -> bool:
	if not has_saved_match():
		return false
	var config := MatchSave.restore_config(saved_match)
	var mode := ModeRegistry.get_mode(config.mode_id)
	match_config = config
	resume_match = saved_match.duplicate(true)
	SceneRouter.goto(mode.game_screen)
	return true


## Takes the saved match from the server when it is newer than this device's copy.
## Returns true when the local copy changed.
func merge_cloud_match(remote: Variant) -> bool:
	if not remote is Dictionary or (remote as Dictionary).is_empty():
		return false
	if float(remote.get("saved_at", 0.0)) <= float(saved_match.get("saved_at", 0.0)):
		return false
	saved_match = (remote as Dictionary).duplicate(true)
	_write_saved_match()
	return true


func _load_saved_match() -> void:
	if not FileAccess.file_exists(SAVED_MATCH_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVED_MATCH_PATH))
	saved_match = parsed if parsed is Dictionary else {}


func _write_saved_match() -> void:
	var file := FileAccess.open(SAVED_MATCH_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Could not save the match (error %d)." % FileAccess.get_open_error())
		return
	file.store_string(JSON.stringify(saved_match))


# --- Stats synced with the server -----------------------------------------

## Stats and history for the signed-in account on the server.
func profile_cloud_data() -> Dictionary:
	return {
		"saved_at": profile_saved_at,
		"avatar_seat": avatar_seat,
		"games_played": games_played,
		"games_won": games_won,
		"match_history": match_history.duplicate(true),
		"rewards": _rewards_data(),
	}


## Takes the stats from the server when they are newer, or when this device has
## none yet (a new phone keeps the account's stats). Returns true when they changed.
func merge_cloud_profile(remote: Variant) -> bool:
	if not remote is Dictionary:
		return false
	var local_empty := games_played == 0 and match_history.is_empty() and coins == 0
	if float(remote.get("saved_at", 0.0)) <= profile_saved_at and not local_empty:
		return false
	avatar_seat = clampi(int(remote.get("avatar_seat", avatar_seat)), 0, BoardLayout.SEAT_COUNT - 1)
	games_played = maxi(0, int(remote.get("games_played", games_played)))
	games_won = clampi(int(remote.get("games_won", games_won)), 0, games_played)
	match_history.clear()
	if remote.get("match_history") is Array:
		for entry in remote.match_history:
			if entry is Dictionary and match_history.size() < HISTORY_LIMIT:
				match_history.append(entry)
	if remote.get("rewards") is Dictionary:
		_apply_rewards_data(remote.rewards)
	profile_saved_at = float(remote.get("saved_at", 0.0))
	_save_profile(false)
	return true


func has_profile() -> bool:
	return not guest_name.is_empty()


## Name shown for you: the online account's name when signed in, else the profile name.
func player_name() -> String:
	if OnlineService.is_signed_in():
		return str(OnlineService.account.get("display_name", guest_name))
	return guest_name if has_profile() else "Guest Player"


func create_guest_profile() -> void:
	guest_name = "Guest %04d" % (randi() % 10000)
	save_profile()


func save_profile() -> void:
	_save_profile()


## Counts the match the result screen shows, once. "You" is the config's owner
## seat (your seat online); in Team Up a win by your teammate is your win too.
func record_completed_match() -> void:
	if match_config == null or last_ranking.is_empty() or not last_match_pending:
		return
	last_match_pending = false
	last_match_coins = 0
	var mode := ModeRegistry.get_mode(match_config.mode_id)
	var winner := match_config.player_at_seat(last_ranking[0])
	if winner == null:
		return
	var you := match_config.owner_seat
	var won := winner.seat == you
	var winner_name := winner.display_name
	if match_config.team_mode:
		var winning_team := match_config.team_for_seat(winner.seat)
		winner_name = "Team %s" % ("A" if winning_team == 0 else "B")
		won = you >= 0 and match_config.team_for_seat(you) == winning_team
	games_played += 1
	if won:
		games_won += 1
	for key in Rewards.match_stats(match_config.mode_id, match_config.team_mode, last_match_online, won):
		stats[key] = int(stats.get(key, 0)) + 1
		_count_event(key)
		_count_mission(key)
	# Your finishing place, kept when the result is clearly yours (online, or you
	# against bots); 0 in pass and play and Team Up.
	var place := 0
	var owner_clear := you >= 0 and (last_match_online or match_config.human_count() == 1)
	if owner_clear:
		for key in match_counts:
			_count_mission(key, int(match_counts[key]))
	match_counts.clear()
	if not match_config.team_mode and owner_clear:
		place = last_ranking.find(you) + 1
	last_match_coins = Rewards.match_coins(last_match_online, place, match_config.team_mode, won, owner_clear, last_match_online and OnlineService.match_had_bots())
	# Online, the server's own count wins (it also adds it to your account for the leaderboard).
	if last_match_online and OnlineService.coins_from_last_result() >= 0:
		last_match_coins = OnlineService.coins_from_last_result()
	coins += last_match_coins
	match_history.push_front({
		"winner": winner_name,
		"place": place,
		"mode": mode.title if mode != null else match_config.mode_id,
		"players": match_config.player_count(),
		"date": Time.get_datetime_string_from_system(),
		"won": won,
		"online": last_match_online,
		"coins": last_match_coins,
	})
	while match_history.size() > HISTORY_LIMIT:
		match_history.pop_back()
	_save_profile()


# --- Rewards ----------------------------------------------------------------

## A counter's value; "games" and "wins" are the overall totals.
func stat(key: String) -> int:
	match key:
		"games":
			return games_played
		"wins":
			return games_won
	return int(stats.get(key, 0))


func can_claim_daily(day: int = Rewards.today()) -> bool:
	return day != daily_last_day


## Coins the daily bonus gives if claimed today.
func daily_bonus_preview(day: int = Rewards.today()) -> int:
	return Rewards.daily_coins(Rewards.next_streak(daily_last_day, daily_streak, day))


## Claims today's bonus. Returns the coins added (0 when already claimed today).
func claim_daily(day: int = Rewards.today()) -> int:
	if not can_claim_daily(day):
		return 0
	daily_streak = Rewards.next_streak(daily_last_day, daily_streak, day)
	daily_last_day = day
	stats["best_streak"] = maxi(int(stats.get("best_streak", 0)), daily_streak)
	var amount := Rewards.daily_coins(daily_streak)
	coins += amount
	_save_profile()
	Reminders.refresh()
	return amount


func achievement_progress(entry: Dictionary) -> int:
	return mini(stat(str(entry.stat)), int(entry.target))


func can_claim_achievement(achievement_id: String) -> bool:
	var entry := Rewards.achievement(achievement_id)
	return not entry.is_empty() and not (achievement_id in claimed_achievements) and achievement_progress(entry) >= int(entry.target)


## Coins for every finished achievement not yet claimed.
func claimable_count() -> int:
	var count := 0
	for entry in Rewards.ACHIEVEMENTS:
		if can_claim_achievement(entry.id):
			count += 1
	if can_claim_event():
		count += 1
	for mission in missions():
		if mission.ready:
			count += 1
	return count


func claim_achievement(achievement_id: String) -> int:
	if not can_claim_achievement(achievement_id):
		return 0
	claimed_achievements.append(achievement_id)
	var amount := int(Rewards.achievement(achievement_id).coins)
	coins += amount
	_save_profile()
	return amount


## Buys a dice style (if affordable) and uses it. Returns false when it cannot.
func buy_dice(style_id: String) -> bool:
	return buy_design_on_device("dice", style_id)


# --- Shop -------------------------------------------------------------------
# Designs (dice and pawns) are bought with coins. Signed in, the server keeps them
# with the account and can also spend bought coins (OnlineService.shop_buy); as a
# guest they are bought here, on this device, with earned coins.

## Earned coins plus bought coins: everything the player can spend in the shop.
func total_coins() -> int:
	return coins + bought_coins


func owned_designs(kind: String) -> Array:
	return owned_tokens if kind == "token" else owned_boards if kind == "board" else owned_dice


func equipped_design(kind: String) -> String:
	return token_look if kind == "token" else board_theme if kind == "board" else dice_style


func owns_design(kind: String, design_id: String) -> bool:
	return design_id in owned_designs(kind)


## Buys a design with earned coins on this device (if affordable) and uses it.
## Owned designs are just put on. Returns false when it cannot.
func buy_design_on_device(kind: String, design_id: String) -> bool:
	var entry := Rewards.design(kind, design_id)
	if entry.is_empty():
		return false
	var owned := owned_designs(kind)
	if not (design_id in owned):
		if coins < int(entry.price):
			return false
		coins -= int(entry.price)
		owned.append(design_id)
	_set_equipped(kind, design_id)
	_save_profile()
	wallet_changed.emit()
	return true


## Plays on a board theme, buying it first when you do not own it yet. False when it cannot.
## Signed in, the Shop's server wallet buys it, like tokens (see use_token).
func use_board_theme(theme_id: String) -> bool:
	return _use_design("board", theme_id)


## Buys (if needed) and uses a design: through the server wallet when signed in, else on this device.
func _use_design(kind: String, design_id: String) -> bool:
	var entry := Rewards.design(kind, design_id)
	if entry.is_empty():
		return false
	if _server_shop():
		if design_id in owned_designs(kind):
			OnlineService.shop_equip(kind, design_id)
			_set_equipped(kind, design_id)
			_save_profile()
			return true
		if total_coins() < int(entry.price):
			return false
		OnlineService.shop_buy(kind, design_id)
		return true
	return buy_design_on_device(kind, design_id)


## Wears a token, buying it first when you do not own it yet. False when it cannot.
## Signed in, the Shop's server wallet buys it (earned coins first, then bought
## coins) and keeps it with the account; the token changes when the server answers.
func use_token(token_id: String) -> bool:
	return _use_design("token", token_id)


## Signed in with the account's wallet loaded: designs are bought on the server.
func _server_shop() -> bool:
	return OnlineService.is_signed_in() and OnlineService.wallet_ready and OnlineService.is_connected_to_server()


func _set_equipped(kind: String, design_id: String) -> void:
	if kind == "token":
		var changed := token_look != design_id
		token_look = design_id
		if changed:
			token_changed.emit()
	elif kind == "board":
		board_theme = design_id
	else:
		dice_style = design_id


## The server bought a design for the account: takes the earned part from the purse.
func spend_earned(amount: int) -> void:
	coins = maxi(0, coins - maxi(0, amount))
	_save_profile()


## Takes the account's wallet from the server: bought coins, owned and used designs.
func apply_wallet(wallet: Dictionary) -> void:
	bought_coins = maxi(0, int(wallet.get("bought", 0)))
	var owned: Dictionary = wallet.get("owned", {}) if wallet.get("owned") is Dictionary else {}
	var equipped: Dictionary = wallet.get("equipped", {}) if wallet.get("equipped") is Dictionary else {}
	for kind in ["dice", "token", "board"]:
		var list := owned_designs(kind)
		for design_id in _strings(owned.get(kind)):
			if not Rewards.design(kind, design_id).is_empty() and not (design_id in list):
				list.append(design_id)
		var want := str(equipped.get(kind, ""))
		if want in list:
			_set_equipped(kind, want)
	_save_profile()
	wallet_changed.emit()


## Signed out: bought coins stay with the account, so they are not shown here.
func clear_wallet() -> void:
	if bought_coins == 0:
		return
	bought_coins = 0
	wallet_changed.emit()


func dice_colors() -> Array[Color]:
	var style := Rewards.dice_style(dice_style)
	return [Color(str(style.body)), Color(str(style.pip))] as Array[Color]


## The weekly challenge with its progress: {event, progress, claimed, days_left}.
func current_event(day: int = Rewards.today()) -> Dictionary:
	var week := Rewards.week_of(day)
	var same_week := week == event_week
	return {
		"event": Rewards.event_for_week(week),
		"progress": event_progress if same_week else 0,
		"claimed": event_claimed if same_week else false,
		"days_left": Rewards.days_left_in_week(day),
	}


func can_claim_event(day: int = Rewards.today()) -> bool:
	var info := current_event(day)
	return not info.claimed and int(info.progress) >= int(info.event.target)


## Books coin-table entries and prizes from the server ({id, coins}), each only once.
## Returns the ids that are booked now, so the server can forget them.
func book_coin_moves(moves: Array) -> Array:
	var ids: Array = []
	var changed := false
	for move in moves:
		if not move is Dictionary or str(move.get("id", "")).is_empty():
			continue
		var id := str(move.id)
		ids.append(id)
		if id in booked_moves:
			continue
		coins = maxi(0, coins + int(move.get("coins", 0)))
		booked_moves.append(id)
		changed = true
	while booked_moves.size() > BOOKED_MOVES_KEPT:
		booked_moves.pop_front()
	if changed:
		_save_profile()
	return ids


## Coins from an online cup prize, handed over by the server once.
func add_cup_prize(amount: int) -> void:
	if amount <= 0:
		return
	coins += amount
	_save_profile()


## Coins for a rewarded video the player watched (see Ads and AdRules).
func add_ad_reward(amount: int) -> void:
	if amount <= 0:
		return
	coins += amount
	_save_profile()


func claim_event(day: int = Rewards.today()) -> int:
	if not can_claim_event(day):
		return 0
	event_claimed = true
	var amount := int(current_event(day).event.coins)
	coins += amount
	_save_profile()
	return amount


## Something you did in the match on screen (see GameEvent): counted when it is finished.
func count_in_match(key: String) -> void:
	match_counts[key] = int(match_counts.get(key, 0)) + 1


func _count_mission(key: String, amount: int = 1, day: int = Rewards.today()) -> void:
	_start_mission_day(day)
	mission_counts[key] = int(mission_counts.get(key, 0)) + amount


func _start_mission_day(day: int) -> void:
	if day != mission_day:
		mission_day = day
		mission_counts = {}
		missions_claimed = []


## Today's missions, each with progress, claimed and ready (to claim); the last one
## (id "all") is the extra for doing all three.
func missions(day: int = Rewards.today()) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var today := day == mission_day
	var done := 0
	for mission in Missions.for_day(day):
		var entry := mission.duplicate()
		entry.progress = mini(int(mission_counts.get(mission.stat, 0)) if today else 0, int(mission.target))
		if entry.progress >= int(mission.target):
			done += 1
		out.append(entry)
	out.append({"id": "all", "text": "Do all three", "target": out.size(), "progress": done, "coins": Missions.ALL_DONE_COINS})
	for entry in out:
		entry.claimed = today and str(entry.id) in missions_claimed
		entry.ready = not entry.claimed and int(entry.progress) >= int(entry.target)
	return out


## Claims a finished mission. Returns the coins added (0 when it cannot be claimed).
func claim_mission(id: String, day: int = Rewards.today()) -> int:
	for entry in missions(day):
		if entry.id == id and entry.ready:
			missions_claimed.append(id)
			coins += int(entry.coins)
			_save_profile()
			return int(entry.coins)
	return 0


func _count_event(key: String) -> void:
	var day := Rewards.today()
	var week := Rewards.week_of(day)
	if week != event_week:
		event_week = week
		event_progress = 0
		event_claimed = false
	if key == str(Rewards.event_for_week(week).stat):
		event_progress += 1


func _rewards_data() -> Dictionary:
	return {
		"coins": coins, "stats": stats.duplicate(), "daily_last_day": daily_last_day, "daily_streak": daily_streak,
		"claimed_achievements": claimed_achievements.duplicate(), "owned_dice": owned_dice.duplicate(), "dice_style": dice_style,
		"owned_tokens": owned_tokens.duplicate(), "token_look": token_look,
		"owned_boards": owned_boards.duplicate(), "board_theme": board_theme,
		"booked_moves": booked_moves.duplicate(),
		"event_week": event_week, "event_progress": event_progress, "event_claimed": event_claimed,
		"mission_day": mission_day, "mission_counts": mission_counts.duplicate(), "missions_claimed": missions_claimed.duplicate(),
	}


func _apply_rewards_data(data: Dictionary) -> void:
	coins = maxi(0, int(data.get("coins", 0)))
	stats.clear()
	if data.get("stats") is Dictionary:
		for key in data.stats:
			stats[str(key)] = maxi(0, int(data.stats[key]))
	daily_last_day = int(data.get("daily_last_day", -1))
	daily_streak = maxi(0, int(data.get("daily_streak", 0)))
	claimed_achievements = _strings(data.get("claimed_achievements"))
	owned_dice = _strings(data.get("owned_dice"))
	if not ("classic" in owned_dice):
		owned_dice.push_front("classic")
	dice_style = str(data.get("dice_style", "classic"))
	if not (dice_style in owned_dice):
		dice_style = "classic"
	# Older versions of the app save no board themes or tokens: keep the ones on this device then.
	if data.has("owned_boards"):
		owned_boards = _strings(data.owned_boards)
		board_theme = str(data.get("board_theme", "classic"))
	if not ("classic" in owned_boards):
		owned_boards.push_front("classic")
	if not (board_theme in owned_boards):
		board_theme = "classic"
	if data.has("owned_tokens"):
		owned_tokens = _strings(data.owned_tokens)
		token_look = str(data.get("token_look", "classic"))
	if not ("classic" in owned_tokens):
		owned_tokens.push_front("classic")
	if not (token_look in owned_tokens):
		token_look = "classic"
	booked_moves = _strings(data.get("booked_moves"))
	event_week = int(data.get("event_week", -1))
	event_progress = maxi(0, int(data.get("event_progress", 0)))
	event_claimed = bool(data.get("event_claimed", false))
	mission_day = int(data.get("mission_day", -1))
	mission_counts = {}
	if data.get("mission_counts") is Dictionary:
		for key in data.mission_counts:
			mission_counts[str(key)] = maxi(0, int(data.mission_counts[key]))
	missions_claimed = _strings(data.get("missions_claimed"))


static func _strings(value: Variant) -> Array:
	var out: Array = []
	if value is Array:
		for item in value:
			if not (str(item) in out):
				out.append(str(item))
	return out


func clear_match_history() -> void:
	match_history.clear()
	games_played = 0
	games_won = 0
	_save_profile()


func _load_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) == OK:
		guest_name = str(cfg.get_value("profile", "guest_name", ""))
		avatar_seat = clampi(int(cfg.get_value("profile", "avatar_seat", 0)), 0, BoardLayout.SEAT_COUNT - 1)
		games_played = maxi(0, int(cfg.get_value("stats", "games_played", 0)))
		games_won = maxi(0, int(cfg.get_value("stats", "games_won", 0)))
		profile_saved_at = float(cfg.get_value("stats", "saved_at", 0.0))
		var saved_history: Variant = cfg.get_value("stats", "match_history", [])
		if saved_history is Array:
			for entry in saved_history:
				if entry is Dictionary:
					match_history.append(entry)
		var saved_rewards: Variant = cfg.get_value("rewards", "data", {})
		_apply_rewards_data(saved_rewards if saved_rewards is Dictionary else {})


## changed: the stats were changed on this device (not taken from the server).
func _save_profile(changed: bool = true) -> void:
	if changed:
		profile_saved_at = Time.get_unix_time_from_system()
	var cfg := ConfigFile.new()
	cfg.set_value("profile", "guest_name", guest_name)
	cfg.set_value("profile", "avatar_seat", avatar_seat)
	cfg.set_value("stats", "games_played", games_played)
	cfg.set_value("stats", "games_won", games_won)
	cfg.set_value("stats", "match_history", match_history)
	cfg.set_value("stats", "saved_at", profile_saved_at)
	cfg.set_value("rewards", "data", _rewards_data())
	var err := cfg.save(PROFILE_PATH)
	if err != OK:
		push_warning("Could not save profile (error %d)." % err)
	if changed:
		progress_saved.emit("profile")
