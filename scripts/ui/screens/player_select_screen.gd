extends BaseScreen
## Mode details and player-count selection (2, 3 or 4 players).

const COUNT_SUBTITLES := {2: "Red vs Yellow", 3: "Red, Green, Yellow", 4: "Everyone or 2 vs 2"}
const TEAM_NOTE := "Red and Yellow play against Green and Blue. Partners never capture each other, a partner who finishes first keeps rolling to move the other's pawns, and the team wins when both partners are home."

var _mode: GameMode
var _count: int = 4
var _team_mode: bool = false
var _team_button: Button
var _team_note: Label
var _options: Dictionary = {}


func build() -> void:
	_mode = ModeRegistry.get_mode(AppState.pending_mode_id)
	if _mode == null:
		_mode = ModeRegistry.get_mode(ClassicMode.ID)
	add_header(_mode.title)
	if _mode.id == ClassicMode.ID:
		_team_button = UIKit.button("", UIKit.ButtonKind.SECONDARY, 62)
		_team_button.pressed.connect(_toggle_team_mode)
		content.add_child(_team_button)
		_team_note = UIKit.label(TEAM_NOTE, 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
		content.add_child(_team_note)
		# The home screen's TEAM UP tile opens this screen with Team Up already on.
		_set_team_mode(AppState.pending_team_mode)
		AppState.pending_team_mode = false

	content.add_child(_hero())

	content.add_child(UIKit.section_label("How many players?"))
	var options_row := HBoxContainer.new()
	options_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options_row.add_theme_constant_override("separation", 14)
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
	option.custom_minimum_size = Vector2(0, 178)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.focus_mode = Control.FOCUS_NONE
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 4)
	option.add_child(box)
	box.add_child(UIKit.title(str(count), 44, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.title("Players", 22, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label(COUNT_SUBTITLES[count], 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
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


## Mode picture, tagline and how it plays, on a card in the mode's colour.
func _hero() -> Control:
	var panel := PanelContainer.new()
	var style := GlossStyle.make(_mode.accent.darkened(0.15), _mode.accent.darkened(0.62), 30, 22)
	style.border_color = Color(1, 1, 1, 0.22)
	style.border_width = 2.0
	style.gloss = 0.12
	style.shadow_color = Color(_mode.accent, 0.30)
	style.shadow_size = 18.0
	style.shadow_offset = Vector2(0, 10)
	panel.add_theme_stylebox_override("panel", style)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 10)
	panel.add_child(stack)
	var art := ModeArt.new(_mode.id)
	art.custom_minimum_size = Vector2(0, 230)
	stack.add_child(art)
	stack.add_child(UIKit.title(_mode.tagline, 28, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	stack.add_child(UIKit.label(_mode.description, 21, Color(1, 1, 1, 0.86), HORIZONTAL_ALIGNMENT_CENTER, true))
	return panel


func _select(count: int) -> void:
	_count = count
	_refresh_options()


func _toggle_team_mode() -> void:
	_set_team_mode(not _team_mode)


func _set_team_mode(on: bool) -> void:
	_team_mode = on
	_team_note.visible = on
	if _team_mode:
		_count = 4
	_team_button.text = "TEAM UP: ON  •  2 vs 2 partners" if _team_mode else "TEAM UP: OFF  •  Everyone for themselves"
	UIKit.style_button(_team_button, Color("14958a") if _team_mode else Palette.BUTTON_BOTTOM.lightened(0.06), Palette.TEXT)
	_refresh_options()


func _refresh_options() -> void:
	for count in _options:
		var option: Button = _options[count]
		option.visible = not _team_mode or count == 4
		var style := UIKit.glass_style(26, 12)
		if count == _count:
			# The chosen count glows gold.
			style.top_color = Color("3b3a8a")
			style.bottom_color = Color("1d2463")
			style.border_color = Palette.GOLD_TOP
			style.border_width = 3.0
			style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.40)
			style.shadow_size = 16.0
			style.shadow_offset = Vector2(0, 4)
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			option.add_theme_stylebox_override(state, style)
		option.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


func _continue() -> void:
	AppState.match_config = MatchConfig.create(_mode.id, _count)
	AppState.match_config.team_mode = _team_mode
	# Partners never capture each other in Team Up.
	AppState.match_config.friendly_capture = false
	SceneRouter.goto("board_select" if _mode.has_board_choice else "lobby")


func handle_back() -> void:
	SceneRouter.goto("home")
