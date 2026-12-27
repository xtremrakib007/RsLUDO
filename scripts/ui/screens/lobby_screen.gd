extends BaseScreen
## Compact lobby layout for phones and tablets. Rules can be expanded on demand.

const MAX_NAME_LENGTH := 14

var _config: MatchConfig
var _name_edits: Array[LineEdit] = []
var _team_options: Array[OptionButton] = []
var _rows_box: VBoxContainer
var _rules_body: VBoxContainer
var _rules_toggle: Button

func build() -> void:
	_config = AppState.match_config
	if _config == null:
		_config = MatchConfig.create(ClassicMode.ID, 4)
		AppState.match_config = _config
	var mode := ModeRegistry.get_mode(_config.mode_id)
	# Your seat starts with your profile name, so wins count for you.
	var you := _config.player_at_seat(_config.owner_seat)
	if you != null and you.display_name == MatchConfig.default_name(you.seat, you.control_type) and AppState.has_profile():
		you.display_name = AppState.player_name().substr(0, MAX_NAME_LENGTH)
	add_header("Game Lobby")
	var subtitle := UIKit.label("%s  •  %d players  •  Human or Bot" % [_config.game_title(), _config.player_count()], 22, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	content.add_child(subtitle)

	_rows_box = VBoxContainer.new()
	_rows_box.add_theme_constant_override("separation", 8)
	content.add_child(_rows_box)
	for i in _config.players.size():
		_rows_box.add_child(_player_row(i, _config.players[i]))

	var rules_card := UIKit.card(Palette.PANEL, 22, 14)
	var rules_column := VBoxContainer.new()
	rules_column.add_theme_constant_override("separation", 8)
	_rules_toggle = UIKit.button("Show match rules  +", UIKit.ButtonKind.GHOST, 48)
	_rules_toggle.add_theme_font_size_override("font_size", 20)
	_rules_toggle.pressed.connect(_toggle_rules)
	rules_column.add_child(_rules_toggle)
	_rules_body = VBoxContainer.new()
	_rules_body.add_theme_constant_override("separation", 4)
	_rules_body.visible = false
	for line in mode.rules_summary(_config):
		_rules_body.add_child(UIKit.label("•  " + line, 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	if _config.team_mode:
		var friendly := CheckButton.new()
		friendly.text = "Partners can capture each other"
		friendly.button_pressed = _config.friendly_capture
		friendly.toggled.connect(func(enabled: bool) -> void: _config.friendly_capture = enabled)
		rules_column.add_child(friendly)
		rules_column.add_child(UIKit.label("Both partners must bring all eight pawns home to win together. A partner who finishes first keeps rolling and moves the other partner's pawns.", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	rules_column.add_child(_rules_body)
	rules_card.add_child(rules_column)
	content.add_child(rules_card)

	var start := UIKit.button("START MATCH", UIKit.ButtonKind.PRIMARY, 76)
	start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start.add_theme_font_size_override("font_size", 25)
	UIKit.style_raised_button(start, UIKit.gold_style(26), UIKit.gold_style(26, true))
	start.pressed.connect(_start)
	content.add_child(start)

func _toggle_rules() -> void:
	_rules_body.visible = not _rules_body.visible
	_rules_toggle.text = "Hide match rules  −" if _rules_body.visible else "Show match rules  +"

func _player_row(index: int, player: LudoPlayer) -> Control:
	var row_card := UIKit.card(Palette.PANEL, 20, 10)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var preview := PawnPreview.new(player.seat, AppState.token_look if player.seat == _config.owner_seat else "classic")
	preview.custom_minimum_size = Vector2(46, 54)
	row.add_child(preview)
	var fields := VBoxContainer.new()
	fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields.add_theme_constant_override("separation", 3)
	fields.add_child(UIKit.title(player.color_name().to_upper() + ("  (YOU)" if player.seat == _config.owner_seat else ""), 17, player.color()))
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(0, 44)
	edit.add_theme_font_size_override("font_size", 19)
	edit.text = player.display_name
	edit.placeholder_text = MatchConfig.default_name(player.seat, player.control_type)
	edit.max_length = MAX_NAME_LENGTH
	edit.select_all_on_focus = true
	edit.text_submitted.connect(func(_text: String) -> void: edit.release_focus())
	fields.add_child(edit)
	_name_edits.append(edit)
	row.add_child(fields)
	var kind := UIKit.button("BOT" if player.is_bot() else "HUMAN", UIKit.ButtonKind.SECONDARY, 66)
	kind.custom_minimum_size = Vector2(104, 58)
	kind.size_flags_horizontal = Control.SIZE_SHRINK_END
	kind.add_theme_font_size_override("font_size", 17)
	UIKit.style_button(kind, Color("315cba"), Color.WHITE, 2, 18, Color("9bbcff"))
	kind.pressed.connect(_toggle_bot.bind(index))
	row.add_child(kind)
	if _config.team_mode:
		var team_select := OptionButton.new()
		team_select.custom_minimum_size = Vector2(112, 58)
		team_select.add_item("TEAM A", 0)
		team_select.add_item("TEAM B", 1)
		team_select.select(_config.team_for_seat(player.seat))
		team_select.item_selected.connect(_set_team.bind(player.seat))
		_team_options.append(team_select)
		row.add_child(team_select)
	row_card.add_child(row)
	return row_card

func _set_team(team_id: int, seat: int) -> void:
	_config.set_team(seat, team_id)


func _toggle_bot(index: int) -> void:
	_keep_names()
	var player: LudoPlayer = _config.players[index]
	var target := LudoPlayer.ControlType.LOCAL_HUMAN if player.is_bot() else LudoPlayer.ControlType.COMPUTER
	if not _config.set_player_control(index, target):
		show_toast("At least one human player is required.")
		return
	_rebuild_rows()

func _keep_names() -> void:
	for i in mini(_name_edits.size(), _config.players.size()):
		var entered := _name_edits[i].text.strip_edges()
		if not entered.is_empty():
			_config.players[i].display_name = entered

func _rebuild_rows() -> void:
	for child in _rows_box.get_children():
		child.queue_free()
	_name_edits.clear()
	_team_options.clear()
	for i in _config.players.size():
		var player_card := _player_row(i, _config.players[i])
		_apply_visual_density(player_card)
		_rows_box.add_child(player_card)

func _start() -> void:
	if _config.team_mode:
		var team_a := 0
		var team_b := 0
		for player in _config.players:
			if _config.team_for_seat(player.seat) == 0:
				team_a += 1
			else:
				team_b += 1
		if team_a != 2 or team_b != 2:
			show_toast("Team Up needs exactly two players on each team.")
			return
	_keep_names()
	for i in _name_edits.size():
		var player: LudoPlayer = _config.players[i]
		var entered: String = _name_edits[i].text.strip_edges()
		player.display_name = entered if not entered.is_empty() else MatchConfig.default_name(player.seat, player.control_type)
	SceneRouter.goto(ModeRegistry.get_mode(_config.mode_id).game_screen)

func handle_back() -> void:
	var mode := ModeRegistry.get_mode(_config.mode_id)
	if mode != null and mode.has_board_choice:
		SceneRouter.goto("board_select")
		return
	AppState.pending_play = PlayChoices.offline_setup(_config)
	SceneRouter.goto("play")
