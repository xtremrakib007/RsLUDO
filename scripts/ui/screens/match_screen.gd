class_name MatchScreen
extends BaseScreen
## Shared match HUD: player panels, dice prompt and message banner.
## Ludo and Snakes & Ladders extend this and add their own board and turn flow.


var _config: MatchConfig
var _mode: GameMode
var _busy := false
var _dice: Dice3DView
var _dice_button: Button
var _dice_pulse: Tween
## Gold glow behind the dice while it waits for a tap.
var _dice_halo: DiceHalo
## seat -> the spot next to that player's name card where the dice sits.
var _dice_slots: Dictionary = {}
var _dice_seat: int = -1
var _dice_moving := false
## Quarter turns the board is shown with (online: your colour at the bottom left).
## Corner 0 is top left, 1 top right, 2 bottom right, 3 bottom left.
var _view_turns: int = 0
var _hint_label: Label
var _panels: Dictionary = {}
var _status_labels: Dictionary = {}
var _banner: PanelContainer
var _banner_label: Label
var _pause_layer: Control
var _pause_panel: Control
## Online only: the turn countdown repeated inside the menu, which never pauses the match.
var _menu_timer_label: Label
var _menu_button: Button
var _marked_open := false


## Boards may use more width than ordinary screens (tablets, landscape).
const MAX_BOARD_WIDTH := 1100.0


## No popup over a running match.
func _invite_style() -> String:
	return "toast"


func _max_content_width() -> float:
	return MAX_BOARD_WIDTH


## The board runs almost edge to edge.
func _side_margins() -> Vector2i:
	return Vector2i(4, 8)


## Room left for the board: the content column's width, and the screen height minus
## the margins, gaps and every other row of the HUD, so the board fills the screen
## without scrolling.
func _board_space(board_control: Control) -> Vector2:
	# Measured from the screen, not the column, which _fit_content_to_board may have narrowed.
	var width := size.x - 2.0 * _side_margins().x
	var height := size.y
	if _margin != null:
		width = size.x - _margin.get_theme_constant("margin_left") - _margin.get_theme_constant("margin_right")
		height -= _margin.get_theme_constant("margin_top") + _margin.get_theme_constant("margin_bottom")
	width = minf(width, _max_content_width())
	var rows := 0
	for child in content.get_children():
		var control := child as Control
		if control == null or not control.visible:
			continue
		rows += 1
		if control != board_control:
			height -= control.get_combined_minimum_size().y
	height -= content.get_theme_constant("separation") * maxi(0, rows - 1)
	# A little slack so a rounding error never brings up the scroll bar.
	return Vector2(width, height - 4.0)


## Narrows the column to the board when the board is limited by height (landscape),
## so the player cards stay next to the board's corners.
func _fit_content_to_board(board_width: float) -> void:
	if content.custom_minimum_size.x > board_width:
		content.custom_minimum_size.x = maxf(board_width, minf(content.custom_minimum_size.x, MAX_CONTENT_WIDTH))


func _exit_tree() -> void:
	# Leaving the board normally (home, results, quitting) is not an interruption.
	if _marked_open:
		AppState.set_match_open(false)
		_marked_open = false


## "1st", "2nd", "3rd", "4th"...
static func place_name(place: int) -> String:
	match place:
		1:
			return "1st"
		2:
			return "2nd"
		3:
			return "3rd"
	return "%dth" % place


## Loads the match settings (or a default) and adds the header. Call first in build().
func _setup_match(default_mode_id: String) -> void:
	_config = AppState.match_config
	if _config == null or ModeRegistry.get_mode(_config.mode_id) == null:
		_config = MatchConfig.create(default_mode_id, 4)
		AppState.match_config = _config
	_mode = ModeRegistry.get_mode(_config.mode_id)
	AppState.match_counts.clear()
	# On this phone your own seat wears your token; online the room says who wears what.
	var you := _config.player_at_seat(_config.owner_seat)
	if you != null and not _is_online():
		you.look = AppState.token_look

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	# Menu button: the only way to pause or leave on devices without a back button (iPhone, iPad, web).
	var menu := Button.new()
	menu.custom_minimum_size = Vector2(58, 58)
	menu.focus_mode = Control.FOCUS_NONE
	menu.tooltip_text = "Menu"
	UIKit.style_button(menu, Palette.PANEL, Palette.TEXT, 1, 18)
	# Online matches cannot be paused, so their menu button does not show a pause sign.
	var menu_icon := GameIcon.new(GameIcon.Kind.MENU if _is_online() else GameIcon.Kind.PAUSE, 30, Palette.TEXT)
	menu_icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.add_child(menu_icon)
	menu.pressed.connect(handle_back)
	menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_menu_button = menu
	header.add_child(menu)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_child(UIKit.title(_config.game_title(), 28, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	titles.add_child(UIKit.label(_subtitle(), 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	header.add_child(titles)
	# Same width as the menu button, so the title stays centred.
	var balance := Control.new()
	balance.custom_minimum_size = Vector2(58, 58)
	balance.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(balance)
	content.add_child(header)


## Adds the overlay layers. Call last in build().
func _finish_setup() -> void:
	# Offline matches are saved every turn; remember the board is open so a reload
	# mid-game comes straight back here.
	if _keeps_match():
		AppState.set_match_open(true)
		_marked_open = true
	# The dice floats above the layout so it can fly between players.
	add_child(_dice_button)
	_build_banner()
	_build_pause_menu()


## False where nothing is saved: online matches live on the server, and the lesson is only practice.
func _keeps_match() -> bool:
	return not _is_online()


func _subtitle() -> String:
	return "%d players - pass and play" % _config.player_count()


## A soft spotlight under the board, drawn into the still background (no extra layer).
func _paint_backdrop(canvas: Control) -> void:
	var s := canvas.size
	var d := minf(maxf(s.x, s.y) * 1.15, s.y * 1.1)
	canvas.draw_texture_rect(_spot_cool(), Rect2(s * 0.5 - Vector2(d, d) * 0.5, Vector2(d, d)), false)
	var w := d * 0.7
	canvas.draw_texture_rect(_spot_warm(), Rect2(s * 0.5 - Vector2(w, w) * 0.5, Vector2(w, w)), false)


static var _cool_spot: Texture2D
static var _warm_spot: Texture2D


static func _spot_cool() -> Texture2D:
	if _cool_spot == null:
		_cool_spot = BaseScreen._glow_texture(Color("7d8bff"), 0.22)
	return _cool_spot


static func _spot_warm() -> Texture2D:
	if _warm_spot == null:
		_warm_spot = BaseScreen._glow_texture(Color("ffd98a"), 0.16)
	return _warm_spot


## The board keeps the background still: moving lights behind it would only cost
## the phone time while pawns move.
func _ambient_enabled() -> bool:
	return false


# --- Player panels ------------------------------------------------------

## The colour shown in a screen corner (0 top left, 1 top right, 2 bottom right,
## 3 bottom left) once the board is turned by _view_turns.
func _seat_at_corner(corner: int) -> int:
	return posmod(corner - _view_turns, 4)


## The row of player cards above (corners 0 and 1) or below (3 and 2) the board.
func _corner_row_for(left_corner: int, right_corner: int) -> Control:
	return _corner_row(_seat_at_corner(left_corner), _seat_at_corner(right_corner))


## The players above (`top`) or below the board, each next to their own yard.
func _players_row(top: bool) -> Control:
	if not _six_arms():
		return _corner_row_for(0, 1) if top else _corner_row_for(3, 2)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	# The yards of the six-armed board clockwise from the top left.
	for place in ([0, 1, 2] if top else [5, 4, 3]):
		var seat := posmod(place - _view_turns, BoardLayout.SIX_ARMS)
		var spot := HBoxContainer.new()
		spot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spot.add_theme_constant_override("separation", 2)
		var panel := _player_panel(seat)
		var slot := _dice_slot(seat)
		# The dice sits on the inner side, so the outer cards reach the screen's edges.
		for part in ([slot, panel] if place in [2, 3] else [panel, slot]):
			spot.add_child(part)
		row.add_child(spot)
	return row


## Five and six players share two rows of three, so their cards are smaller.
func _six_arms() -> bool:
	return BoardLayout.arms_for(_config.player_count()) == BoardLayout.SIX_ARMS


func _corner_row(left_seat: int, right_seat: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	# Name panels share the width left beside the dice spots, so names are not cut short.
	row.add_child(_player_panel(left_seat))
	row.add_child(_dice_slot(left_seat))
	row.add_child(_dice_slot(right_seat))
	row.add_child(_player_panel(right_seat))
	return row


## Empty space beside a player's card where the dice goes on their turn.
func _dice_slot(seat: int) -> Control:
	var slot := Control.new()
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _config.player_at_seat(seat) == null:
		return slot
	slot.custom_minimum_size = Vector2(84, 84) if _six_arms() else Vector2(108, 108)
	slot.item_rect_changed.connect(_snap_dice)
	# A tap on the spot counts as a tap on the dice when the dice belongs there,
	# so a tap still lands while the dice is flying in.
	slot.mouse_filter = Control.MOUSE_FILTER_STOP
	slot.gui_input.connect(func(event: InputEvent) -> void:
		if _dice_tap_event(event) and seat == _dice_seat:
			slot.accept_event()
			_on_dice_pressed())
	_dice_slots[seat] = slot
	return slot


func _player_panel(seat: int) -> Control:
	var player := _config.player_at_seat(seat)
	if player == null:
		var empty := Control.new()
		empty.custom_minimum_size = Vector2(0, 84 if _six_arms() else 108)
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		return empty
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := HBoxContainer.new()
	var small := _six_arms()
	row.add_theme_constant_override("separation", 4 if small else 8)
	# The player's own pawn as their picture, standing on a ring of their colour.
	var avatar := PawnPreview.new(seat, player.look)
	avatar.custom_minimum_size = Vector2(32, 42) if small else Vector2(40, 50)
	avatar.draw.connect(func() -> void:
		var c := avatar.size * Vector2(0.5, 0.66)
		avatar.draw_set_transform(c, 0.0, Vector2(1.0, 0.38))
		avatar.draw_circle(Vector2.ZERO, avatar.size.x * 0.42, Color(player.color(), 0.55))
		avatar.draw_arc(Vector2.ZERO, avatar.size.x * 0.42, 0.0, TAU, 24, player.color().lightened(0.4), 2.0, true)
		avatar.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE))
	row.add_child(avatar)
	var texts := VBoxContainer.new()
	texts.add_theme_constant_override("separation", 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_label := UIKit.title(player.display_name, 16 if small else 18)
	name_label.custom_minimum_size = Vector2(0, 0)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	texts.add_child(name_label)
	var status := UIKit.label("", 13 if small else 14, Palette.TEXT_MUTED)
	if small:
		# A long line must not push the neighbours' cards off the screen.
		status.clip_text = true
	texts.add_child(status)
	row.add_child(texts)
	panel.add_child(row)
	_panels[seat] = panel
	_status_labels[seat] = status
	return panel


## Highlights the current player and updates each panel's status line.
func _refresh_panels(current_seat: int, game_over: bool) -> void:
	var player := _config.player_at_seat(current_seat)
	# Keep the dice neutral; do not advertise the active seat with turn-colour UI.
	var colors := AppState.dice_colors()
	_dice.body_color = colors[0]
	_dice.pip_color = colors[1]
	if current_seat != _dice_seat:
		_move_dice_to(current_seat)
	for seat in _panels:
		var panel: PanelContainer = _panels[seat]
		panel.add_theme_stylebox_override("panel", UIKit.glass_style(16, 5) if _six_arms() else UIKit.glass_style(20, 8))
		var place := _finish_place(seat)
		(_status_labels[seat] as Label).text = ("%s place" % place_name(place)) if place > 0 else _panel_status(seat)


## Second line of a player panel. Override per game.
func _panel_status(_seat: int) -> String:
	return ""


## The place a player has already finished in (1 for 1st), or 0 while they are still racing.
## Override per game.
func _finish_place(_seat: int) -> int:
	return 0


## True once every player still racing is a bot (offline). The bots then play faster,
## so nobody waits long for the last places to be decided.
func _only_bots_racing() -> bool:
	if _is_online() or _config == null:
		return false
	var racing := 0
	for seat in _config.seats():
		if _finish_place(seat) > 0:
			continue
		racing += 1
		if not _config.is_bot(seat):
			return false
	return racing > 0


## A bot's thinking pause, shorter once only bots are left racing.
func _bot_pause(seconds: float) -> float:
	return seconds * 0.4 if _only_bots_racing() else seconds


func _name(seat: int) -> String:
	var player := _config.player_at_seat(seat)
	return player.display_name if player != null else Palette.seat_name(seat)


# --- Dice ---------------------------------------------------------------

## The action prompt and dice. No active-player colour or turn banner is shown.
func _dice_panel() -> Control:
	var panel := UIKit.card(Palette.PANEL, 22, 12)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	_hint_label = UIKit.label("", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	texts.add_child(_hint_label)
	row.add_child(texts)

	_dice_button = Button.new()
	_dice_button.size = Vector2(76, 76)
	_dice_button.focus_mode = Control.FOCUS_NONE
	UIKit.style_button(_dice_button, Color(0, 0, 0, 0), Palette.TEXT, 0, 24)
	_dice_halo = DiceHalo.new()
	_dice_halo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dice_button.add_child(_dice_halo)
	_dice = Dice3DView.new()
	_dice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dice_button.add_child(_dice)
	UIKit.ignore_mouse_recursive(_dice_button)
	UIKit.add_press_feedback(_dice_button)
	_dice_button.pressed.connect(_on_dice_pressed)
	panel.add_child(row)
	# Offline the dice and the glowing pawns show what to do, so the hint bar is
	# hidden and the board gets its space. Online it shows the turn timer and who
	# the game is waiting for.
	panel.visible = _is_online()
	return panel


## Flies the dice to the spot beside this player's card, tumbling on the way.
func _move_dice_to(seat: int) -> void:
	var slot: Control = _dice_slots.get(seat)
	if slot == null:
		return
	var first := _dice_seat == -1
	_dice_seat = seat
	if first or not is_inside_tree():
		_snap_dice()
		return
	_dice_moving = true
	var target := slot.global_position - global_position
	var tween := create_tween().set_parallel()
	tween.tween_property(_dice_button, "position", target, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(_dice_button, "size", slot.size, 0.4)
	tween.tween_property(_dice_button, "rotation", TAU, 0.4).from(0.0).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	await tween.finished
	_dice_button.rotation = 0.0
	_dice_moving = false
	_snap_dice()


func _process(_delta: float) -> void:
	_snap_dice()


## Keeps the dice exactly on its slot (after layout changes).
func _snap_dice() -> void:
	if _dice_moving or _dice_button == null:
		return
	var slot: Control = _dice_slots.get(_dice_seat)
	if slot == null:
		return
	var target := slot.global_position - global_position
	if _dice_button.position != target or _dice_button.size != slot.size:
		_dice_button.position = target
		_dice_button.size = slot.size
		_dice_button.pivot_offset = slot.size * 0.5


## True for the press of a mouse click or a touch.
static func _dice_tap_event(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		return (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT
	return event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed


## Override: what happens when the dice is tapped.
func _on_dice_pressed() -> void:
	pass


func _animate_dice(value: int) -> void:
	# The camera looks straight down at the dice, so its bounces are shown by growing
	# (closer) and shrinking (back on the table) in step with the 3D tumble.
	_dice.pivot_offset = _dice.size * 0.5
	var lift := create_tween()
	lift.tween_property(_dice, "scale", Vector2(1.34, 1.34), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	lift.tween_property(_dice, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	lift.tween_property(_dice, "scale", Vector2(1.12, 1.12), 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	lift.tween_property(_dice, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await _dice.roll_to(value)
	if lift.is_valid():
		lift.kill()
	_dice_landed(value)
	var pop := create_tween()
	pop.tween_property(_dice, "scale", Vector2(1.18, 1.18) if value == 6 else Vector2(1.12, 1.12), 0.08)
	pop.tween_property(_dice, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await pop.finished


## A ring of light where the dice lands; a six gets a shower of gold stars.
func _dice_landed(value: int) -> void:
	if _dice_button == null:
		return
	var centre := _dice_button.position + _dice_button.size * 0.5
	var r := _dice_button.size.x * 0.5
	Fx.ring(self, centre, Color(1, 1, 1, 0.7), r * 1.5, 0.4, maxf(2.0, r * 0.08))
	if value == 6:
		Fx.ring(self, centre, Palette.GOLD_TOP, r * 2.3, 0.6, maxf(3.0, r * 0.12))
		Fx.burst(self, centre, Palette.GOLD_TOP, 18, r * 1.4, true)


func _start_dice_pulse() -> void:
	_stop_dice_pulse()
	_dice_pulse = create_tween().set_loops()
	_dice_pulse.tween_property(_dice, "scale", Vector2(1.08, 1.08), 0.45).set_trans(Tween.TRANS_SINE)
	_dice_pulse.tween_property(_dice, "scale", Vector2.ONE, 0.45).set_trans(Tween.TRANS_SINE)
	if _dice_halo != null:
		_dice_halo.active = true


func _stop_dice_pulse() -> void:
	if _dice_pulse != null and _dice_pulse.is_valid():
		_dice_pulse.kill()
	_dice.scale = Vector2.ONE
	if _dice_halo != null:
		_dice_halo.active = false


# --- Messages and timing ------------------------------------------------

func _build_banner() -> void:
	_banner = PanelContainer.new()
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.anchor_left = 0.1
	_banner.anchor_right = 0.9
	_banner.anchor_top = 0.45
	_banner.anchor_bottom = 0.45
	_banner.grow_vertical = Control.GROW_DIRECTION_BOTH
	_banner_label = UIKit.title("", 32, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_banner.add_child(_banner_label)
	_banner.modulate.a = 0.0
	add_child(_banner)


func _show_banner(text: String, color: Color) -> void:
	_banner_label.text = text
	# Glossy glass in the message's colour, with a glowing edge.
	var style := GlossStyle.make(Color("2a3a78"), Color("111c43"), 22, 16)
	style.border_color = color
	style.border_width = 2.5
	style.gloss = 0.12
	style.shadow_color = Color(color, 0.35)
	style.shadow_size = 18.0
	_banner.add_theme_stylebox_override("panel", style)
	_banner.pivot_offset = _banner.size * 0.5
	_banner.scale = Vector2(0.6, 0.6)
	var tween := _banner.create_tween()
	tween.tween_property(_banner, "modulate:a", 1.0, 0.12)
	tween.parallel().tween_property(_banner, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	tween.tween_interval(0.78)
	tween.tween_property(_banner, "modulate:a", 0.0, 0.25)
	tween.parallel().tween_property(_banner, "scale", Vector2(1.08, 1.08), 0.25)
	Fx.burst(self, _banner.position + _banner.size * 0.5, color.lightened(0.25), 10, minf(_banner.size.x * 0.25, 120.0), true)


## Waits using a tween owned by this screen, so nothing resumes after the screen closes.
func _wait(seconds: float) -> void:
	var tween := create_tween()
	tween.tween_interval(seconds)
	await tween.finished


## Overridden by boards that can play online matches.
func _is_online() -> bool:
	return false


## Your finished place in an online match (1 for 1st), or 0. Overridden online.
func _local_finish_place() -> int:
	return 0


func _finish_match(ranking: Array[int]) -> void:
	AppState.last_ranking = ranking
	AppState.last_match_pending = true
	AppState.last_match_online = _is_online()
	AppState.last_match_tournament_id = OnlineService.match_tournament_id if _is_online() else ""
	await _wait(1.2)
	SceneRouter.goto("result")


# --- Pause (offline only) -------------------------------------------------

## Node whose animations freeze while paused (the board).
func _pausable() -> Node:
	return null


func _build_pause_menu() -> void:
	_pause_layer = Control.new()
	_pause_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_layer.visible = false
	add_child(_pause_layer)

	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_layer.add_child(dim)

	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause_layer.add_child(centre)
	var panel := UIKit.card(Palette.BG_TOP, 32, 32)
	panel.custom_minimum_size = Vector2(540, 0)
	centre.add_child(panel)
	_pause_panel = panel

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	panel.add_child(box)
	if _is_online() and OnlineService.watching:
		box.add_child(UIKit.title("Watching live", 46, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		box.add_child(UIKit.label("You are watching this cup match. The players can't see or hear you.", 20, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		_menu_timer_label = UIKit.label("", 22, Palette.ACCENT, HORIZONTAL_ALIGNMENT_CENTER, true)
		box.add_child(_menu_timer_label)
		var keep := UIKit.button("Keep Watching")
		keep.pressed.connect(_toggle_pause)
		box.add_child(keep)
		var stop := UIKit.button("Stop Watching", UIKit.ButtonKind.GHOST)
		stop.pressed.connect(_stop_watching)
		box.add_child(stop)
		return
	if _is_online():
		# Online matches keep running on the server; the menu only offers leaving.
		box.add_child(UIKit.title("Online match", 46, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		var finished := _local_finish_place()
		if finished > 0:
			# You already have your place; the others play on for the next places.
			box.add_child(UIKit.label("You finished %s. The others are still playing for the next places. Watch, or leave now: your place is kept." % place_name(finished), 20, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		else:
			box.add_child(UIKit.label("Online matches can't be paused. The turn timer keeps running while this menu is open, and when it runs out the dice rolls or a pawn moves for you. Leaving forfeits your seat.", 20, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		_menu_timer_label = UIKit.label("", 22, Palette.ACCENT, HORIZONTAL_ALIGNMENT_CENTER, true)
		box.add_child(_menu_timer_label)
		var back := UIKit.button("Watch the Game" if finished > 0 else "Back to Game")
		back.pressed.connect(_toggle_pause)
		box.add_child(back)
		var entry := int(OnlineService.room_snapshot.get("entry", 0))
		if finished == 0 and entry > 0:
			box.add_child(UIKit.label("If you leave now you lose your entry of %d coins." % entry, 18, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER, true))
		var leave := UIKit.button("Leave (place kept)" if finished > 0 else "Forfeit and Leave", UIKit.ButtonKind.GHOST)
		leave.pressed.connect(_forfeit_online)
		box.add_child(leave)
		return
	box.add_child(UIKit.title("Paused", 54, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	var resume := UIKit.button("Resume")
	resume.pressed.connect(_toggle_pause)
	box.add_child(resume)
	var restart := UIKit.button("Restart Match", UIKit.ButtonKind.SECONDARY)
	restart.pressed.connect(SceneRouter.goto.bind(_mode.game_screen))
	box.add_child(restart)
	var quit := UIKit.button("Save and Quit", UIKit.ButtonKind.GHOST)
	quit.pressed.connect(SceneRouter.goto.bind("home"))
	box.add_child(quit)
	var note := "Saved to your account. Continue it from the home screen on any device." if OnlineService.is_signed_in() else "Your game is saved. Continue it from the home screen."
	box.add_child(UIKit.label(note, 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))


func _stop_watching() -> void:
	OnlineService.stop_watching()
	SceneRouter.goto("tournaments")


func _forfeit_online() -> void:
	OnlineService.forfeit()
	SceneRouter.goto("tournaments" if not OnlineService.match_tournament_id.is_empty() else "online")


func is_paused() -> bool:
	return _pause_layer != null and _pause_layer.visible


func _toggle_pause() -> void:
	_pause_layer.visible = not _pause_layer.visible
	var frozen := _pausable()
	if frozen != null and not _is_online():
		frozen.process_mode = Node.PROCESS_MODE_DISABLED if _pause_layer.visible else Node.PROCESS_MODE_INHERIT
	if _pause_layer.visible:
		_pause_panel.pivot_offset = _pause_panel.size * 0.5
		_pause_panel.scale = Vector2(0.9, 0.9)
		var tween := create_tween()
		tween.tween_property(_pause_panel, "scale", Vector2.ONE, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func handle_back() -> void:
	if _pause_layer != null and _is_online() and not _pause_layer.visible:
		# Rebuilt each time: the online menu changes once you have finished.
		_pause_layer.queue_free()
		_pause_layer = null
	if _pause_layer == null:
		_build_pause_menu()
	_toggle_pause()


func _center_vertically() -> bool:
	return true
