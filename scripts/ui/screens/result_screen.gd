extends BaseScreen
## Match result: winner, finishing places, play again or go home.

const PLACES := ["1st", "2nd", "3rd", "4th"]
## Gold, silver and bronze for the first three places.
const MEDAL_COLORS := [Color("ffd65a"), Color("d7dee8"), Color("e09a5c")]


func build() -> void:
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	var config: MatchConfig = AppState.match_config
	var ranking: Array[int] = AppState.last_ranking
	if config == null or ranking.is_empty():
		content.add_child(UIKit.title("Match over", 56, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		_add_buttons(config != null)
		return

	AudioManager.play_win()
	AppState.record_completed_match()
	var winner := config.player_at_seat(ranking[0])
	var hero := CenterContainer.new()
	var preview := PawnPreview.new(winner.seat)
	preview.custom_minimum_size = Vector2(220, 240)
	hero.add_child(preview)
	content.add_child(hero)
	var winning_title := ("TEAM %s WINS!" % ("A" if config.team_for_seat(winner.seat) == 0 else "B")) if config.team_mode else ("%s wins!" % winner.display_name)
	content.add_child(UIKit.title(winning_title, 60, winner.color().lightened(0.3), HORIZONTAL_ALIGNMENT_CENTER))
	var your_place := _your_place(config, ranking)
	if your_place > 1:
		content.add_child(UIKit.title("You finished %s" % PLACES[your_place - 1], 34, MEDAL_COLORS[your_place - 1] if your_place <= 3 else Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	var mode := ModeRegistry.get_mode(config.mode_id)
	content.add_child(UIKit.label(mode.title, 28, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))

	var table := UIKit.card()
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 14)
	for i in ranking.size():
		var player := config.player_at_seat(ranking[i])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 16)
		var place := UIKit.title(PLACES[i], 30, MEDAL_COLORS[i] if i < MEDAL_COLORS.size() and not config.team_mode else (Palette.ACCENT if i == 0 else Palette.TEXT_MUTED))
		place.custom_minimum_size = Vector2(80, 0)
		row.add_child(place)
		row.add_child(UIKit.color_dot(player.color(), 34))
		var name_label := UIKit.title(player.display_name, 30)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		rows.add_child(row)
	table.add_child(rows)
	content.add_child(table)
	content.add_child(UIKit.spacer())
	_add_buttons(true)
	_celebrate(preview)


## Your place (1 for 1st) when the result is clearly yours: online, or offline
## with one person against bots. 0 in pass and play and Team Up.
static func _your_place(config: MatchConfig, ranking: Array[int]) -> int:
	if config.team_mode or config.owner_seat < 0:
		return 0
	if not AppState.last_match_online and config.human_count() != 1:
		return 0
	return ranking.find(config.owner_seat) + 1


func _add_buttons(can_replay: bool) -> void:
	if AppState.last_match_online:
		_add_online_buttons()
		return
	if can_replay:
		var again := UIKit.button("Play Again")
		var mode := ModeRegistry.get_mode(AppState.match_config.mode_id)
		again.pressed.connect(SceneRouter.goto.bind(mode.game_screen if mode != null else "home"))
		content.add_child(again)
	var home := UIKit.button("Home", UIKit.ButtonKind.SECONDARY)
	home.pressed.connect(SceneRouter.goto.bind("home"))
	content.add_child(home)


func _add_online_buttons() -> void:
	if not AppState.last_match_tournament_id.is_empty():
		var bracket := UIKit.button("Tournament Bracket")
		bracket.pressed.connect(SceneRouter.goto.bind("tournaments"))
		content.add_child(bracket)
	else:
		var again := UIKit.button("Rematch")
		again.pressed.connect(_rematch)
		content.add_child(again)
		var lobby := UIKit.button("Online Lobby", UIKit.ButtonKind.SECONDARY)
		lobby.pressed.connect(_leave_to_online)
		content.add_child(lobby)
	var home := UIKit.button("Home", UIKit.ButtonKind.SECONDARY)
	home.pressed.connect(SceneRouter.goto.bind("home"))
	content.add_child(home)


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


func handle_back() -> void:
	SceneRouter.goto("online" if AppState.last_match_online else "home")


func _center_vertically() -> bool:
	return true
