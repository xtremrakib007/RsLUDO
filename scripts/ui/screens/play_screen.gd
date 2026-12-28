extends BaseScreen
## The play-mode picker: a big title, the game picture, round variation buttons
## (Classic and Quick online, Classic and Snake Ludo on this phone), how many players,
## a Team Up switch where it applies, a big start button and, for online play,
## a "Have a room code?" bar fixed to the bottom.
## Online choices hand over to the online screen, which connects (and asks to sign in
## the first time) and then finds the match or makes the room.

const JOIN_BAR_HEIGHT := 112

var kind: String = PlayChoices.ONLINE
var variation: String = PlayChoices.CLASSIC
var count: int = 4
var team: bool = false

var _title: Label
var _art_box: Control
var _art: ModeArt
var _medallions: Dictionary = {}
var _medals: Dictionary = {}
var _note: Label
var _count_buttons: Dictionary = {}
var _team_row: Button
var _team_check: Control
var _start: Button
var _coins: Button
var _entry: EntryPicker
var _join_bar: PanelContainer
var _code: LineEdit


func build() -> void:
	var setup: Dictionary = AppState.pending_play
	kind = str(setup.get("kind", PlayChoices.ONLINE))
	if not kind in [PlayChoices.ONLINE, PlayChoices.FRIENDS, PlayChoices.OFFLINE]:
		kind = PlayChoices.ONLINE
	count = int(setup.get("count", 4))
	if str(setup.get("variation", "")) in PlayChoices.variations(kind):
		variation = str(setup.variation)
	if not count in PlayChoices.counts(variation):
		count = 4
	team = bool(setup.get("team", false)) and PlayChoices.team_allowed(variation, count)
	content.add_theme_constant_override("separation", 14)
	content.add_child(_top_row())
	content.add_child(_title_pill())
	content.add_child(_picture())
	content.add_child(_variation_section())
	content.add_child(_count_section())
	content.add_child(_team_switch())
	content.add_child(TokenButton.new())
	_entry = EntryPicker.new(true)
	_entry.picked.connect(func(_amount: int) -> void: _refresh())
	content.add_child(_entry)
	_start = UIKit.button(PlayChoices.start_label(kind), UIKit.ButtonKind.PRIMARY, 84)
	_start.name = "Start"
	_start.add_theme_font_size_override("font_size", 30)
	_start.pressed.connect(start)
	content.add_child(_start)
	content.add_child(UIKit.label(PlayChoices.subtitle(kind), 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	if kind != PlayChoices.OFFLINE:
		_join_bar = _build_join_bar()
		add_child(_join_bar)
		_finish_join_bar.call_deferred()
	_refresh()


func _top_row() -> Control:
	var row := HBoxContainer.new()
	_coins = LobbyKit.coin_pill(AppState.coins, SceneRouter.goto.bind("rewards"))
	row.add_child(_coins)
	AppState.token_changed.connect(_show_coins)
	row.add_child(UIKit.spacer(false))
	(row.get_child(1) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close := Button.new()
	close.name = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(64, 64)
	var normal := UIKit.raised_style(Color("d8423a"), 32, false, 4)
	var pressed := UIKit.raised_style(Color("d8423a"), 32, true, 4)
	for style in [normal, pressed]:
		style.border_color = Color(1, 1, 1, 0.6)
		style.border_width = 2.0
	UIKit.style_raised_button(close, normal, pressed)
	var x := GameIcon.new(GameIcon.Kind.CLOSE, 40)
	x.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	close.add_child(x)
	close.pressed.connect(handle_back)
	UIKit.add_press_feedback(close)
	row.add_child(close)
	return row


func _show_coins() -> void:
	(_coins.find_child("Amount", true, false) as Label).text = LobbyKit.short_number(AppState.coins)


func _title_pill() -> Control:
	var panel := PanelContainer.new()
	var style := UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.5), 22, Color(Palette.GOLD_TOP, 0.35), 2, 16)
	panel.add_theme_stylebox_override("panel", style)
	_title = UIKit.title(PlayChoices.title(kind, count), 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	_title.add_theme_color_override("font_outline_color", Color("5a3200"))
	_title.add_theme_constant_override("outline_size", 6)
	panel.add_child(_title)
	return panel


func _picture() -> Control:
	_art_box = Control.new()
	_art_box.custom_minimum_size = Vector2(0, 230)
	# The picture grows into the spare height on tall screens.
	_art_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_art_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if Fx.full():
		var glow := Fx.rays(Color(1.0, 0.88, 0.5, 0.22), 12)
		glow.reach_factor = 1.1
		glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_art_box.add_child(glow)
	_art_box.resized.connect(_place_art)
	return _art_box


## The game picture stays a sensible size in the middle of its area, however tall that is.
func _place_art() -> void:
	if not is_instance_valid(_art) or _art_box.size.y <= 0.0:
		return
	var side := minf(minf(_art_box.size.y, _art_box.size.x), 330.0 * _screen_density)
	_art.custom_minimum_size = Vector2.ZERO
	_art.size = Vector2(side, side)
	_art.position = (_art_box.size - _art.size) * 0.5


func _variation_section() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_heading("SELECT VARIATION"))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var games := PlayChoices.variations(kind)
	row.add_theme_constant_override("separation", 28 if games.size() <= 3 else 6)
	for id in games:
		var button := Button.new()
		button.name = "Variation" + str(id).capitalize().replace(" ", "")
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(150, 150)
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
		var stack := VBoxContainer.new()
		stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.add_theme_constant_override("separation", 4)
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(stack)
		var holder := CenterContainer.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var medal := LobbyKit.Medallion.new(_variation_icon(id))
		holder.add_child(medal)
		_medals[id] = medal
		stack.add_child(holder)
		var label := UIKit.title(PlayChoices.VARIATION_TITLES[id], 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
		label.name = "Caption"
		stack.add_child(label)
		button.pressed.connect(pick_variation.bind(id))
		UIKit.add_press_feedback(button)
		row.add_child(button)
		_medallions[id] = button
	box.add_child(row)
	_note = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_note)
	return box


static func _variation_icon(id: String) -> int:
	match id:
		PlayChoices.QUICK:
			return GameIcon.Kind.BOLT
		PlayChoices.KILL:
			return GameIcon.Kind.SWORDS
		PlayChoices.SNAKE:
			return GameIcon.Kind.SNAKE
	return GameIcon.Kind.COIN_STAR


func _count_section() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_heading("PLAYERS"))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	for n in PlayChoices.COUNTS:
		var button := Button.new()
		button.name = "Count%d" % n
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(122, 92)
		button.pressed.connect(pick_count.bind(n))
		var stack := VBoxContainer.new()
		stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.add_theme_constant_override("separation", 2)
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(stack)
		stack.add_child(UIKit.title(str(n), 30, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		var dots := HBoxContainer.new()
		dots.alignment = BoxContainer.ALIGNMENT_CENTER
		dots.add_theme_constant_override("separation", 5 if n <= 4 else 3)
		dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for seat in MatchConfig.seats_for_count(n):
			dots.add_child(UIKit.color_dot(Palette.seat_color(seat), 18 if n <= 4 else 13))
		stack.add_child(dots)
		UIKit.add_press_feedback(button)
		row.add_child(button)
		_count_buttons[n] = button
	box.add_child(row)
	return box


## "Play TEAM UP 2 vs 2" with a tick box; shown for Classic with four players.
func _team_switch() -> Control:
	_team_row = Button.new()
	_team_row.name = "TeamUp"
	_team_row.focus_mode = Control.FOCUS_NONE
	_team_row.custom_minimum_size = Vector2(0, 74)
	var style := UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.45), 20, Color(1, 1, 1, 0.14), 2, 0)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		_team_row.add_theme_stylebox_override(state, style)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 20
	row.offset_right = -16
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_team_row.add_child(row)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.add_theme_constant_override("separation", 0)
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texts.add_child(UIKit.title("Play TEAM UP 2 vs 2", 20, Palette.TEXT))
	texts.add_child(UIKit.label("Partners sit opposite and win together.", 14, Palette.TEXT_MUTED))
	row.add_child(texts)
	_team_check = Control.new()
	_team_check.custom_minimum_size = Vector2(46, 46)
	_team_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_team_check.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_team_check.draw.connect(_draw_team_check)
	row.add_child(_team_check)
	_team_row.pressed.connect(func() -> void: set_team(not team))
	return _team_row


func _draw_team_check() -> void:
	var r := Rect2(Vector2.ZERO, _team_check.size).grow(-3)
	_team_check.draw_style_box(UIKit.flat_style(Color("3b3a8a") if team else Color("0b1640"), 10, Palette.GOLD_TOP, 3, 0), r)
	if team:
		var s := r.size.x
		var points := PackedVector2Array([r.position + Vector2(s * 0.22, s * 0.52), r.position + Vector2(s * 0.42, s * 0.72), r.position + Vector2(s * 0.8, s * 0.3)])
		_team_check.draw_polyline(points, Palette.GOLD_TOP, maxf(3.0, s * 0.12), true)


func _build_join_bar() -> PanelContainer:
	var bar := PanelContainer.new()
	bar.name = "JoinBar"
	var style := GlossStyle.make(Color("1d2b66"), Color("0b1236"), 0, 0)
	style.border_color = Color(Palette.GOLD_TOP, 0.35)
	style.border_width = 2.0
	style.content_margin_top = 14
	style.content_margin_bottom = 16
	bar.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	bar.add_child(row)
	row.add_child(UIKit.label("Have a room code?", 17, Palette.TEXT_MUTED))
	_code = LineEdit.new()
	_code.name = "Code"
	_code.placeholder_text = "8 letters"
	_code.max_length = PlayChoices.CODE_LENGTH
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code.custom_minimum_size = Vector2(0, 60)
	_code.add_theme_font_size_override("font_size", 20)
	_code.add_theme_stylebox_override("normal", UIKit.flat_style(Palette.FIELD, 16, Palette.PANEL_BORDER, 2, 12))
	_code.add_theme_stylebox_override("focus", UIKit.flat_style(Palette.FIELD, 16, Palette.GOLD_TOP, 2, 12))
	_code.text_submitted.connect(func(_text: String) -> void: join())
	row.add_child(_code)
	var join_button := UIKit.button("JOIN", UIKit.ButtonKind.SECONDARY, 60)
	join_button.name = "Join"
	join_button.custom_minimum_size.x = 120
	join_button.pressed.connect(join)
	row.add_child(join_button)
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	return bar


func _finish_join_bar() -> void:
	if not is_instance_valid(_join_bar):
		return
	_apply_visual_density(_join_bar)
	_fit_layout()


func _fills_screen() -> bool:
	return true


func _bottom_reserve() -> int:
	return int(JOIN_BAR_HEIGHT * _screen_density) if is_instance_valid(_join_bar) else 0


func _fit_layout() -> void:
	super._fit_layout()
	if is_instance_valid(_join_bar) and size.x > 0.0:
		var side := maxf(16.0, (size.x - _max_content_width()) * 0.5)
		var style := _join_bar.get_theme_stylebox("panel")
		style.content_margin_left = side
		style.content_margin_right = side


func _heading(text: String) -> Control:
	var label := UIKit.title(text, 22, Palette.GOLD_SOFT, HORIZONTAL_ALIGNMENT_CENTER)
	return label


func pick_variation(id: String) -> void:
	if id in PlayChoices.variations(kind):
		variation = id
		if not count in PlayChoices.counts(variation):
			count = 4
		_refresh()


func pick_count(n: int) -> void:
	if n in PlayChoices.counts(variation):
		count = n
		_refresh()


func set_team(on: bool) -> void:
	team = on and PlayChoices.team_allowed(variation, count)
	_refresh()


func _refresh() -> void:
	if not PlayChoices.team_allowed(variation, count):
		team = false
	_title.text = PlayChoices.title(kind, count)
	for id in _medallions:
		var button: Button = _medallions[id]
		var on: bool = id == variation
		(_medals[id] as LobbyKit.Medallion).picked = on
		(button.find_child("Caption", true, false) as Label).add_theme_color_override("font_color", Palette.GOLD_TOP if on else Palette.TEXT_MUTED)
	_note.text = PlayChoices.note(kind, variation, count)
	for n in _count_buttons:
		var button: Button = _count_buttons[n]
		button.visible = n in PlayChoices.counts(variation)
		var normal := UIKit.raised_style(Color("2a3f8f") if n == count else Color("1a2a5e"), 22, false, 6)
		var pressed := UIKit.raised_style(Color("2a3f8f") if n == count else Color("1a2a5e"), 22, true, 6)
		if n == count:
			for style in [normal, pressed]:
				style.border_color = Palette.GOLD_TOP
				style.border_width = 3.0
				style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.35)
		UIKit.style_raised_button(button, normal, pressed)
	_team_row.visible = PlayChoices.team_allowed(variation, count)
	_team_check.queue_redraw()
	_entry.allowed = PlayChoices.entry_allowed(kind, team)
	_entry.show_for(count)
	if is_instance_valid(_art):
		_art.queue_free()
	_art = ModeArt.new(SnakesLaddersMode.ID if variation == PlayChoices.SNAKE else ClassicMode.ID, count)
	_art_box.add_child(_art)
	_place_art()


## START: online choices go to the online screen, which connects and then runs them;
## on this phone it opens the lobby (or the board picker for Snake Ludo).
func start() -> void:
	var entry := OnlineService.picked_entry if PlayChoices.entry_allowed(kind, team) else 0
	if not OnlineService.entry_problem(entry).is_empty():
		show_toast(OnlineService.entry_problem(entry))
		return
	var action := PlayChoices.start_action(kind, variation, count, team, entry)
	if action.kind == "offline":
		AppState.match_config = MatchConfig.create(str(action.mode), int(action.count))
		AppState.match_config.team_mode = bool(action.team)
		AppState.match_config.rules.first_capture_wins = bool(action.get("kill_game", false))
		# Partners never capture each other in Team Up.
		AppState.match_config.friendly_capture = false
		var mode := ModeRegistry.get_mode(str(action.mode))
		SceneRouter.goto("board_select" if mode != null and mode.has_board_choice else "lobby")
		return
	AppState.pending_online_action = action
	SceneRouter.goto("online")


func join() -> void:
	var code := PlayChoices.clean_code(_code.text if is_instance_valid(_code) else "")
	if code.is_empty():
		show_toast("Room codes are 8 letters or numbers.")
		return
	AppState.pending_online_action = {"kind": "join", "code": code}
	SceneRouter.goto("online")


func handle_back() -> void:
	SceneRouter.goto("home")
