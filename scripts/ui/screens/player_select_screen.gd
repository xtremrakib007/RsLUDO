extends BaseScreen
## Mode details and player-count selection (2, 3 or 4 players).

const COUNT_SUBTITLES := {2: "Red vs Yellow", 3: "Red, Green, Yellow", 4: "Everyone or 2 vs 2"}

var _mode: GameMode
var _count: int = 4
var _team_mode: bool = false
var _team_button: Button
var _options: Dictionary = {}


func build() -> void:
	_mode = ModeRegistry.get_mode(AppState.pending_mode_id)
	if _mode == null:
		_mode = ModeRegistry.get_mode(ClassicMode.ID)
	add_header(_mode.title)
	if _mode.id == ClassicMode.ID:
		_team_button = UIKit.button("TEAM UP: OFF  •  Play individually", UIKit.ButtonKind.SECONDARY, 62)
		_team_button.pressed.connect(_toggle_team_mode)
		content.add_child(_team_button)

	var about := UIKit.card(Palette.PANEL, 24, 18)
	var about_row := HBoxContainer.new()
	about_row.add_theme_constant_override("separation", 14)
	about_row.add_child(ModeArt.new(_mode.id))
	var text := UIKit.label(_mode.description, 26, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	about_row.add_child(text)
	about.add_child(about_row)
	content.add_child(about)

	content.add_child(UIKit.section_label("How many players?"))
	var options_row := HBoxContainer.new()
	options_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options_row.add_theme_constant_override("separation", 18)
	for count in MatchConfig.SUPPORTED_PLAYER_COUNTS:
		var option := _count_option(count)
		options_row.add_child(option)
		_options[count] = option
	content.add_child(options_row)
	_refresh_options()

	content.add_child(UIKit.label("Play locally with friends or add computer-controlled bot players in the lobby.", 19, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))

	var next := UIKit.button("Continue")
	next.pressed.connect(_continue)
	content.add_child(next)


func _count_option(count: int) -> Button:
	var option := Button.new()
	option.custom_minimum_size = Vector2(0, 126)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.focus_mode = Control.FOCUS_NONE
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 10)
	option.add_child(box)
	box.add_child(UIKit.title("%d Players" % count, 30, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label(COUNT_SUBTITLES[count], 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	var dots := HBoxContainer.new()
	dots.alignment = BoxContainer.ALIGNMENT_CENTER
	dots.add_theme_constant_override("separation", 10)
	for seat in MatchConfig.seats_for_count(count):
		dots.add_child(UIKit.color_dot(Palette.seat_color(seat), 26))
	box.add_child(dots)
	UIKit.ignore_mouse_recursive(option)
	UIKit.add_press_feedback(option)
	option.pressed.connect(_select.bind(count))
	return option


func _select(count: int) -> void:
	_count = count
	_refresh_options()


func _toggle_team_mode() -> void:
	_team_mode = not _team_mode
	if _team_mode:
		_count = 4
	_team_button.text = "TEAM UP: ON  •  Cooperative 2 vs 2" if _team_mode else "TEAM UP: OFF  •  Play individually"
	_refresh_options()


func _refresh_options() -> void:
	for count in _options:
		var option: Button = _options[count]
		option.visible = not _team_mode or count == 4
		if count == _count:
			UIKit.style_button(option, Color(Palette.ACCENT, 0.18), Palette.TEXT, 4, 30, Palette.ACCENT)
		else:
			UIKit.style_button(option, Palette.PANEL, Palette.TEXT, 2, 30)


func _continue() -> void:
	AppState.match_config = MatchConfig.create(_mode.id, _count)
	AppState.match_config.team_mode = _team_mode
	AppState.match_config.friendly_capture = true
	SceneRouter.goto("board_select" if _mode.has_board_choice else "lobby")


func handle_back() -> void:
	SceneRouter.goto("home")
