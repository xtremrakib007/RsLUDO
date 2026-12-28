extends BaseScreen
## Match result: winner, finishing places, play again or go home.

const PLACES := ["1st", "2nd", "3rd", "4th", "5th", "6th"]
## Gold, silver and bronze for the first three places.
const MEDAL_COLORS := [Color("ffd65a"), Color("d7dee8"), Color("e09a5c")]

## "Watch a video: double your coins" (Android app only; hidden until a video is ready).
var _double_button: Button
## A win to celebrate and share (see WinCard.is_win).
var _won := false


func build() -> void:
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	var config: MatchConfig = AppState.match_config
	var ranking: Array[int] = AppState.last_ranking
	if config == null or ranking.is_empty():
		content.add_child(UIKit.title("Match over", 56, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		_add_buttons(config != null)
		return

	# Your own win gets the fanfare and fireworks; somebody else's a short jingle.
	_won = not (AppState.last_match_online and OnlineService.watching) and WinCard.is_win(config, ranking, _owner_is_clear(config))
	if _won:
		AudioManager.play_victory()
	else:
		AudioManager.play_win()
	# First time this result is shown (it is counted once, even if the screen opens again).
	var fresh := AppState.last_match_pending
	AppState.record_completed_match()
	var winner := config.player_at_seat(ranking[0])
	var hero := CenterContainer.new()
	# Slowly turning rays of light and twinkles behind the winner.
	var rays := Fx.rays(Color(winner.color().lerp(Palette.GOLD_TOP, 0.55), 0.20))
	rays.custom_minimum_size = Vector2(520, 300)
	hero.add_child(rays)
	var preview := PawnPreview.new(winner.seat, winner.look)
	preview.custom_minimum_size = Vector2(220, 240)
	hero.add_child(preview)
	Fx.add_sparkles(rays, 12, Palette.GOLD_TOP.lerp(Color.WHITE, 0.4))
	content.add_child(hero)
	var winning_title := ("TEAM %s WINS!" % ("A" if config.team_for_seat(winner.seat) == 0 else "B")) if config.team_mode else ("%s wins!" % winner.display_name)
	content.add_child(UIKit.title(winning_title, 60, winner.color().lightened(0.3), HORIZONTAL_ALIGNMENT_CENTER))
	var your_place := _your_place(config, ranking)
	var team_line := team_result_text(config, ranking, _owner_is_clear(config))
	if team_line != "":
		content.add_child(UIKit.title(team_line, 34, Palette.ACCENT, HORIZONTAL_ALIGNMENT_CENTER))
	if your_place > 1:
		content.add_child(UIKit.title("You finished %s" % PLACES[your_place - 1], 34, MEDAL_COLORS[your_place - 1] if your_place <= 3 else Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	content.add_child(UIKit.label(config.game_title(), 28, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	if AppState.last_match_coins > 0:
		var coins_row := coins_won_row(AppState.last_match_coins)
		content.add_child(coins_row)
		if Fx.can_draw():
			# The coins count up once the row has appeared.
			var amount_label := coins_row.get_child(1) as Label
			var amount := AppState.last_match_coins
			(func() -> void: Fx.count_up(amount_label, 0, amount, 1.0, "+%d coins", 0.45)).call_deferred()
		if fresh:
			_add_double_button()
	var table := OnlineService.table_result() if AppState.last_match_online else {}
	if not table_text(table).is_empty():
		var prize_line := UIKit.title(table_text(table), 26, Palette.GOLD_TOP if int(table.prize) > 0 else Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER)
		prize_line.name = "TableResult"
		content.add_child(prize_line)
	# Outside cups, a finished match counts toward the next full-screen ad.
	if fresh and AppState.last_match_tournament_id.is_empty():
		Ads.count_finished_match()

	var places := UIKit.card()
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 14)
	for i in ranking.size():
		var player := config.player_at_seat(ranking[i])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 16)
		var place: Label
		if config.team_mode:
			# Team Up has no places: both partners of the winning team win.
			var team := config.team_for_seat(player.seat)
			var won := team == config.team_for_seat(winner.seat)
			place = UIKit.title("TEAM %s" % ("A" if team == 0 else "B"), 24, Palette.GOLD_TOP if won else Palette.TEXT_MUTED)
			place.custom_minimum_size = Vector2(120, 0)
		else:
			place = UIKit.title(PLACES[i], 30, MEDAL_COLORS[i] if i < MEDAL_COLORS.size() else Palette.TEXT_MUTED)
			place.custom_minimum_size = Vector2(80, 0)
		row.add_child(place)
		row.add_child(UIKit.color_dot(player.color(), 34))
		var name_label := UIKit.title(player.display_name, 30)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		rows.add_child(row)
	places.add_child(rows)
	content.add_child(places)
	content.add_child(UIKit.spacer())
	if _won:
		var share := UIKit.button("SHARE YOUR WIN", UIKit.ButtonKind.SECONDARY)
		share.name = "ShareWin"
		share.pressed.connect(_share_win)
		content.add_child(share)
	_add_buttons(true)
	_celebrate(preview)


## What the coin table did for you: {"entry", "prize"} -> a line, or "" for a free match.
static func table_text(table: Dictionary) -> String:
	var entry := int(table.get("entry", 0))
	var prize := int(table.get("prize", 0))
	if entry <= 0:
		return ""
	if prize > entry:
		return "Table prize: +%d coins" % prize
	return "Your entry of %d coins came back" % entry if prize == entry else "Entry: -%d coins" % entry


## "+100 coins" with a coin, centred, for what the match added to your purse.
static func coins_won_row(amount: int) -> Control:
	var row := HBoxContainer.new()
	row.name = "CoinsWon"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	row.add_child(UIKit.coin_icon(40))
	row.add_child(UIKit.title("+%d coins" % amount, 34, Palette.GOLD_TOP))
	return row


## Your place (1 for 1st) when the result is clearly yours: online, or offline
## with one person against bots. 0 in pass and play and Team Up.
static func _your_place(config: MatchConfig, ranking: Array[int]) -> int:
	if config.team_mode or not _owner_is_clear(config):
		return 0
	return ranking.find(config.owner_seat) + 1


## True when "you" is one known seat: online, or offline with one person against bots.
static func _owner_is_clear(config: MatchConfig) -> bool:
	if config.owner_seat < 0:
		return false
	return AppState.last_match_online or config.human_count() == 1


## Team Up line under the winning team: whether your team won, or "" outside Team Up
## (or when it is not clear which seat is yours).
static func team_result_text(config: MatchConfig, ranking: Array[int], owner_clear: bool) -> String:
	if not config.team_mode or not owner_clear or ranking.is_empty():
		return ""
	if config.team_for_seat(config.owner_seat) == config.team_for_seat(ranking[0]):
		return "You and your partner won!"
	return "Your team lost this time"


func _add_buttons(can_replay: bool) -> void:
	if AppState.last_match_online:
		_add_online_buttons()
		return
	if can_replay:
		var again := UIKit.button("Play Again")
		var mode := ModeRegistry.get_mode(AppState.match_config.mode_id)
		again.pressed.connect(_leave.bind(mode.game_screen if mode != null else "home"))
		content.add_child(again)
	var home := UIKit.button("Home", UIKit.ButtonKind.SECONDARY)
	home.pressed.connect(_leave.bind("home"))
	content.add_child(home)


func _add_online_buttons() -> void:
	if not AppState.last_match_tournament_id.is_empty():
		var bracket := UIKit.button("Tournament Bracket")
		bracket.pressed.connect(SceneRouter.goto.bind("tournaments"))
		content.add_child(bracket)
	else:
		var again := UIKit.button("Free Rematch" if int(OnlineService.table_result().entry) > 0 else "Rematch")
		again.pressed.connect(_rematch)
		content.add_child(again)
		var lobby := UIKit.button("Online Lobby", UIKit.ButtonKind.SECONDARY)
		lobby.pressed.connect(_leave_to_online)
		content.add_child(lobby)
	# The people you just played with are at the top of "Played with lately" there.
	var friends := UIKit.button("Add Friends", UIKit.ButtonKind.SECONDARY)
	friends.pressed.connect(SceneRouter.goto.bind("friends"))
	content.add_child(friends)
	var home := UIKit.button("Home", UIKit.ButtonKind.SECONDARY)
	# Rematch and the lobby keep players together, so only Home may show an ad,
	# and never after a cup match.
	if AppState.last_match_tournament_id.is_empty():
		home.pressed.connect(_leave.bind("home"))
	else:
		home.pressed.connect(SceneRouter.goto.bind("home"))
	content.add_child(home)


## Goes to screen_id, after a full-screen ad when one is due (Android app only).
func _leave(screen_id: String) -> void:
	Ads.then_maybe_interstitial(SceneRouter.goto.bind(screen_id))


func _share_win() -> void:
	var popup := ShareWinPopup.new(AppState.match_config, AppState.last_ranking, _owner_is_clear(AppState.match_config))
	popup.said.connect(show_toast)
	add_child(popup)


func _add_double_button() -> void:
	var amount := AdRules.double_amount(AppState.last_match_coins, not AppState.last_match_tournament_id.is_empty())
	if not Ads.available() or amount <= 0 or Ads.double_videos_left() <= 0:
		return
	_double_button = UIKit.button("▶  WATCH VIDEO: +%d COINS" % amount, UIKit.ButtonKind.SECONDARY, 56)
	_double_button.name = "DoubleCoins"
	_double_button.pressed.connect(_watch_to_double)
	_double_button.visible = Ads.rewarded_ready()
	Ads.rewarded_ready_changed.connect(_on_video_ready)
	var holder := CenterContainer.new()
	holder.add_child(_double_button)
	content.add_child(holder)


func _on_video_ready(ready: bool) -> void:
	if is_instance_valid(_double_button) and not _double_button.disabled:
		_double_button.visible = ready


func _watch_to_double() -> void:
	_double_button.disabled = true
	Ads.watch_to_double(AppState.last_match_coins, not AppState.last_match_tournament_id.is_empty(), _on_doubled)


func _on_doubled(coins: int) -> void:
	if not is_instance_valid(_double_button):
		return
	if coins <= 0:
		_double_button.disabled = false
		_double_button.visible = Ads.rewarded_ready()
		show_toast("Watch the whole video to get the coins.")
		return
	_double_button.text = "+%d COINS ADDED" % coins
	AudioManager.play_win()
	show_toast("+%d coins! Thanks for watching." % coins)


## Reopens the same online room so everyone still there can play again.
func _rematch() -> void:
	OnlineService.rematch()
	SceneRouter.goto("online")


func _leave_to_online() -> void:
	if OnlineService.is_connected_to_server() and not OnlineService.room_snapshot.is_empty():
		OnlineService.leave_room()
	SceneRouter.goto("online")


func _celebrate(target: Control) -> void:
	target.pivot_offset = target.custom_minimum_size * 0.5
	var tween := create_tween().set_loops(3)
	tween.tween_property(target, "scale", Vector2(1.12, 1.12), 0.22).set_trans(Tween.TRANS_SINE)
	tween.tween_property(target, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_SINE)
	# Confetti over the whole screen, and a burst of gold behind the winner.
	Fx.confetti(self, 3.5, 90)
	if _won:
		Fx.fireworks(self)
	_winner_burst.call_deferred(target)


func _winner_burst(target: Control) -> void:
	if not is_instance_valid(target) or not target.is_inside_tree():
		return
	var at := target.global_position - global_position + target.size * 0.5
	Fx.ring(self, at, Palette.GOLD_TOP, 220.0, 0.7, 8.0)
	Fx.burst(self, at, Palette.GOLD_TOP, 24, 150.0, true)


func handle_back() -> void:
	SceneRouter.goto("online" if AppState.last_match_online else "home")


func _center_vertically() -> bool:
	return true
