extends BaseScreen
## Mode details, player count (2, 3 or 4) and how many of them are bots.

const COUNT_SUBTITLES := {2: "Head to head", 3: "Three-way race", 4: "Everyone plays"}

var _mode: GameMode
var _count: int = 4
var _bots: int = 0
var _options: Dictionary = {}
var _bot_row: HBoxContainer
var _bot_options: Dictionary = {}
var _team_by_seat: Dictionary = {0: 0, 2: 0, 1: 1, 3: 1}
var _team_buttons: Dictionary = {}
var _friendly_kill := true
var _friendly_enabled: Button
var _friendly_disabled: Button


func build() -> void:
	_mode = ModeRegistry.get_mode(AppState.pending_mode_id)
	if _mode == null:
		_mode = ModeRegistry.get_mode(ClassicMode.ID)
	add_header(_mode.title)

	var about := UIKit.card()
	var about_row := HBoxContainer.new()
	about_row.add_theme_constant_override("separation", 22)
	about_row.add_child(ModeArt.new(_mode.id))
	var text := UIKit.label(_mode.description, 26, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	about_row.add_child(text)
	about.add_child(about_row)
	content.add_child(about)

	if _mode.id == TeamLudoMode.ID:
		_count = 4
		content.add_child(UIKit.section_label("Team match · 4 players"))
		content.add_child(UIKit.label("Two teams of two. Each player controls their own four pawns.", 24, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		_add_team_setup()
	else:
		content.add_child(UIKit.section_label("How many players?"))
		var options_row := HBoxContainer.new()
		options_row.add_theme_constant_override("separation", 18)
		for count in MatchConfig.SUPPORTED_PLAYER_COUNTS:
			var option := _count_option(count)
			options_row.add_child(option)
			_options[count] = option
		content.add_child(options_row)

	content.add_child(UIKit.section_label("How many are computer players?"))
	_bot_row = HBoxContainer.new()
	_bot_row.add_theme_constant_override("separation", 12)
	content.add_child(_bot_row)
	_refresh_options()

	content.add_child(UIKit.label("People share this device and take turns. Bots play like strong human players. You can pick colours and switch players between human and bot in the lobby.", 24, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	content.add_child(UIKit.spacer())

	var next := UIKit.button("Continue")
	next.pressed.connect(_continue)
	content.add_child(next)


func _add_team_setup() -> void:
	content.add_child(UIKit.section_label("Choose teams"))
	var team_card := UIKit.card()
	var team_list := VBoxContainer.new()
	team_list.add_theme_constant_override("separation", 12)
	for seat in [0, 1, 2, 3]:
		var row := HBoxContainer.new()
		var player_label := UIKit.label("%s Player" % Palette.seat_name(seat), 25, Palette.TEXT)
		player_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(UIKit.color_dot(Palette.seat_color(seat), 28))
		row.add_child(player_label)
		var team_button := UIKit.button("", UIKit.ButtonKind.SECONDARY, 92)
		team_button.pressed.connect(_toggle_team.bind(seat))
		row.add_child(team_button)
		team_list.add_child(row)
		_team_buttons[seat] = team_button
	team_card.add_child(team_list)
	content.add_child(team_card)
	var randomize := UIKit.button("Randomize Teams", UIKit.ButtonKind.SECONDARY)
	randomize.pressed.connect(_randomize_teams)
	content.add_child(randomize)
	_refresh_team_buttons()
	content.add_child(UIKit.section_label("Friendly Kill"))
	content.add_child(UIKit.label("Choose whether teammates can capture each other's pawns. This setting cannot change after the match starts.", 22, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	var friendly_row := HBoxContainer.new()
	friendly_row.add_theme_constant_override("separation", 12)
	_friendly_enabled = UIKit.button("Enabled", UIKit.ButtonKind.SECONDARY)
	_friendly_disabled = UIKit.button("Disabled", UIKit.ButtonKind.SECONDARY)
	_friendly_enabled.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_friendly_disabled.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_friendly_enabled.pressed.connect(_set_friendly_kill.bind(true))
	_friendly_disabled.pressed.connect(_set_friendly_kill.bind(false))
	friendly_row.add_child(_friendly_enabled)
	friendly_row.add_child(_friendly_disabled)
	content.add_child(friendly_row)
	_refresh_friendly_buttons()


func _toggle_team(seat: int) -> void:
	_team_by_seat[seat] = 1 - int(_team_by_seat.get(seat, 0))
	_refresh_team_buttons()


func _randomize_teams() -> void:
	var seats: Array[int] = [0, 1, 2, 3]
	seats.shuffle()
	_team_by_seat = {seats[0]: 0, seats[1]: 0, seats[2]: 1, seats[3]: 1}
	_refresh_team_buttons()


func _refresh_team_buttons() -> void:
	var counts := [0, 0]
	for seat in [0, 1, 2, 3]:
		var team_id := int(_team_by_seat.get(seat, -1))
		if team_id in [0, 1]:
			counts[team_id] += 1
		var button: Button = _team_buttons[seat]
		button.text = "Team A" if team_id == 0 else "Team B"
		var color := Palette.ACCENT if team_id == 0 else Palette.CLASSIC_ACCENT
		UIKit.style_button(button, Color(color, 0.2), Palette.TEXT, 3, 24, color)
	if _team_buttons.size() == 4:
		var valid: bool = counts[0] == 2 and counts[1] == 2
		# The Continue button is validated again on submit; this label gives immediate feedback.
		if not valid:
			show_toast("Assign exactly two players to each team.")


func _set_friendly_kill(enabled: bool) -> void:
	_friendly_kill = enabled
	_refresh_friendly_buttons()


func _refresh_friendly_buttons() -> void:
	if _friendly_enabled == null or _friendly_disabled == null:
		return
	for pair in [[_friendly_enabled, true], [_friendly_disabled, false]]:
		var button: Button = pair[0]
		var selected: bool = pair[1] == _friendly_kill
		UIKit.style_button(button, Color(Palette.ACCENT, 0.2) if selected else Palette.PANEL, Palette.TEXT, 3 if selected else 2, 24, Palette.ACCENT if selected else Palette.PANEL_BORDER)


func _count_option(count: int) -> Button:
	var option := Button.new()
	option.custom_minimum_size = Vector2(0, 190)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.focus_mode = Control.FOCUS_NONE
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 10)
	option.add_child(box)
	box.add_child(UIKit.title("%d Players" % count, 32, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label(COUNT_SUBTITLES[count], 20, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	var dots := HBoxContainer.new()
	dots.alignment = BoxContainer.ALIGNMENT_CENTER
	dots.add_theme_constant_override("separation", 10)
	for seat in MatchConfig.seats_for_count(count):
		dots.add_child(UIKit.color_dot(Palette.seat_color(seat), 28))
	box.add_child(dots)
	UIKit.ignore_mouse_recursive(option)
	UIKit.add_press_feedback(option)
	option.pressed.connect(_select.bind(count))
	return option


func _select(count: int) -> void:
	_count = count
	_bots = mini(_bots, count - 1)
	_refresh_options()


func _select_bots(bots: int) -> void:
	_bots = bots
	_refresh_options()


## Bot choices: from none up to all but one player (someone has to play!).
func _rebuild_bot_options() -> void:
	for child in _bot_row.get_children():
		child.queue_free()
	_bot_options.clear()
	for bots in _count:
		var text := "No bots" if bots == 0 else ("1 bot" if bots == 1 else "%d bots" % bots)
		var b := UIKit.button(text, UIKit.ButtonKind.SECONDARY, 84)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 26)
		b.pressed.connect(_select_bots.bind(bots))
		_bot_row.add_child(b)
		_bot_options[bots] = b


func _refresh_options() -> void:
	for count in _options:
		var option: Button = _options[count]
		if count == _count:
			UIKit.style_button(option, Color(Palette.ACCENT, 0.18), Palette.TEXT, 4, 30, Palette.ACCENT)
		else:
			UIKit.style_button(option, Palette.PANEL, Palette.TEXT, 2, 30)
	if _bot_options.size() != _count:
		_rebuild_bot_options()
	for bots in _bot_options:
		var b: Button = _bot_options[bots]
		if bots == _bots:
			UIKit.style_button(b, Color(Palette.ACCENT, 0.18), Palette.TEXT, 4, 26, Palette.ACCENT)
		else:
			UIKit.style_button(b, Palette.PANEL, Palette.TEXT, 2, 26)


func _continue() -> void:
	AppState.match_config = MatchConfig.create(_mode.id, _count, _bots)
	if AppState.match_config == null:
		show_toast("Could not create this match.")
		return
	if _mode.id == TeamLudoMode.ID:
		AppState.match_config.team_by_seat = _team_by_seat.duplicate(true)
		AppState.match_config.friendly_kill = _friendly_kill
		if not AppState.match_config.validate_team_setup():
			show_toast("Assign exactly two players to each team.")
			return
	SceneRouter.goto("board_select" if _mode.has_board_choice else "lobby")


func handle_back() -> void:
	SceneRouter.goto("home")
