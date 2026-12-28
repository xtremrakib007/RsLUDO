extends BaseScreen
## Rewards: daily bonus, achievements, tokens, board themes and dice styles bought with coins.

var _coins_label: Label
var _daily_box: VBoxContainer
var _missions_box: VBoxContainer
var _achievements_box: VBoxContainer
var _dice_box: GridContainer
var _boards_box: GridContainer
## Free coins for a video (Android app only).
var _video_button: Button
var _video_note: Label


func build() -> void:
	add_header("Rewards")
	var balance := UIKit.card(Color("3a2a63"), 22, 16)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_child(UIKit.coin_icon(40))
	_coins_label = UIKit.title("", 30, Color("ffe17a"))
	_coins_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_coins_label)
	var events := UIKit.button("WEEKLY EVENT", UIKit.ButtonKind.SECONDARY, 52)
	events.pressed.connect(SceneRouter.goto.bind("events"))
	row.add_child(events)
	balance.add_child(row)
	content.add_child(balance)

	content.add_child(UIKit.section_label("DAILY BONUS"))
	_daily_box = VBoxContainer.new()
	content.add_child(_daily_box)
	content.add_child(UIKit.section_label("TODAY'S MISSIONS"))
	_missions_box = VBoxContainer.new()
	content.add_child(_missions_box)
	if Ads.available():
		content.add_child(UIKit.section_label("FREE COINS"))
		content.add_child(_free_coins_card())
	content.add_child(UIKit.section_label("ACHIEVEMENTS"))
	_achievements_box = VBoxContainer.new()
	_achievements_box.add_theme_constant_override("separation", 8)
	content.add_child(_achievements_box)
	content.add_child(UIKit.section_label("YOUR TOKEN"))
	content.add_child(TokenButton.new())
	AppState.token_changed.connect(_refresh)
	content.add_child(UIKit.section_label("BOARD THEMES"))
	_boards_box = _shop_grid()
	content.add_child(_boards_box)
	content.add_child(UIKit.section_label("DICE STYLES"))
	_dice_box = _shop_grid()
	content.add_child(_dice_box)
	content.add_child(UIKit.label("Coins are earned by playing and are kept with your profile (and your account when signed in). They cannot be bought.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	_refresh()


func _refresh() -> void:
	_coins_label.text = "%d coins" % AppState.coins
	_build_daily()
	_build_missions()
	_build_achievements()
	_build_boards()
	_build_dice()
	# Rebuilt rows get the same phone/tablet sizing as the first build.
	if is_node_ready():
		for box in [_daily_box, _missions_box, _achievements_box, _boards_box, _dice_box]:
			_apply_visual_density(box)


func _build_daily() -> void:
	_clear(_daily_box)
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	var days := HBoxContainer.new()
	days.add_theme_constant_override("separation", 6)
	var ready := AppState.can_claim_daily()
	# The streak the next claim would reach, so the row shows today's place in the week.
	var next := Rewards.next_streak(AppState.daily_last_day, AppState.daily_streak, Rewards.today()) if ready else AppState.daily_streak
	var position := posmod(next - 1, Rewards.DAILY_COINS.size())
	for i in Rewards.DAILY_COINS.size():
		var done := i < position or (i == position and not ready)
		var today := i == position and ready
		var tile := UIKit.card(Color("2fbf71") if done else (Color("ffcf3f") if today else Color("22305f")), 14, 6)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var stack := VBoxContainer.new()
		stack.add_child(UIKit.label("Day %d" % (i + 1), 12, Color("182044") if today else Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		stack.add_child(UIKit.title(str(Rewards.DAILY_COINS[i]), 16, Color("182044") if today else Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
		tile.add_child(stack)
		days.add_child(tile)
	column.add_child(days)
	var claim := UIKit.button("CLAIM %d COINS" % AppState.daily_bonus_preview() if ready else "COME BACK TOMORROW", UIKit.ButtonKind.PRIMARY if ready else UIKit.ButtonKind.GHOST, 58)
	claim.disabled = not ready
	claim.pressed.connect(_claim_daily)
	column.add_child(claim)
	column.add_child(UIKit.label("Claim every day to climb the streak. Missing a day starts again at day 1.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	card.add_child(column)
	_daily_box.add_child(card)


## Three goals for today, and an extra for doing them all.
func _build_missions() -> void:
	_clear(_missions_box)
	var card := UIKit.card(Color("173b79"), 20, 14)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	for mission in AppState.missions():
		var row := HBoxContainer.new()
		row.name = "Mission_" + str(mission.id)
		row.add_theme_constant_override("separation", 12)
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		texts.add_child(UIKit.label("%s  •  %d/%d" % [mission.text, mission.progress, mission.target], 17, Color("7dffa8") if mission.claimed else Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, true))
		var bar := ProgressBar.new()
		bar.max_value = float(mission.target)
		bar.value = float(mission.progress)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 10)
		texts.add_child(bar)
		row.add_child(texts)
		var action := UIKit.button("DONE" if mission.claimed else "+%d" % mission.coins, UIKit.ButtonKind.PRIMARY if mission.ready else UIKit.ButtonKind.GHOST, 52)
		action.name = "Claim"
		action.custom_minimum_size.x = 96
		action.disabled = not mission.ready
		action.pressed.connect(_claim_mission.bind(str(mission.id)))
		row.add_child(action)
		column.add_child(row)
	column.add_child(UIKit.label("New missions every day. Captures and pawns count when the match is finished, online or against bots.", 14, Color("d8eaff"), HORIZONTAL_ALIGNMENT_CENTER, true))
	card.add_child(column)
	_missions_box.add_child(card)


func _claim_mission(id: String) -> void:
	var amount := AppState.claim_mission(id)
	if amount > 0:
		AudioManager.play_win()
		show_toast("+%d coins!" % amount)
	_refresh()


## "Watch a short video for 50 coins", a few times a day.
func _free_coins_card() -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	card.name = "FreeCoins"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_child(UIKit.title("Watch a short video", 20))
	_video_note = UIKit.label("", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	texts.add_child(_video_note)
	row.add_child(texts)
	_video_button = UIKit.button("+%d" % AdRules.FREE_COINS, UIKit.ButtonKind.PRIMARY, 56)
	_video_button.custom_minimum_size.x = 120
	_video_button.icon = UIKit.coin_texture(24)
	_video_button.pressed.connect(_watch_video)
	row.add_child(_video_button)
	card.add_child(row)
	Ads.rewarded_ready_changed.connect(_show_video_state.unbind(1))
	_show_video_state()
	return card


func _show_video_state() -> void:
	if not is_instance_valid(_video_button):
		return
	var left := Ads.free_videos_left()
	if left <= 0:
		_video_note.text = "No more videos today. Come back tomorrow."
		_video_button.disabled = true
	elif not Ads.rewarded_ready():
		_video_note.text = "Getting a video ready…  %d left today." % left
		_video_button.disabled = true
	else:
		_video_note.text = "%d coins each time, %d left today." % [AdRules.FREE_COINS, left]
		_video_button.disabled = false


func _watch_video() -> void:
	_video_button.disabled = true
	Ads.watch_for_free_coins(_on_video_done)


func _on_video_done(amount: int) -> void:
	if not is_inside_tree():
		return
	if amount > 0:
		AudioManager.play_win()
		show_toast("+%d coins! Thanks for watching." % amount)
		_refresh()
	else:
		show_toast("Watch the whole video to get the coins.")
	_show_video_state()


func _build_achievements() -> void:
	_clear(_achievements_box)
	for entry in Rewards.ACHIEVEMENTS:
		var claimed: bool = entry.id in AppState.claimed_achievements
		var progress := AppState.achievement_progress(entry)
		var card := UIKit.card(Palette.PANEL, 18, 12)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.add_child(UIKit.title(("✓ " if claimed else "") + str(entry.title), 19, Color("7dffa8") if claimed else Palette.TEXT))
		texts.add_child(UIKit.label("%s  •  %d/%d" % [entry.text, progress, entry.target], 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		var bar := ProgressBar.new()
		bar.max_value = float(entry.target)
		bar.value = float(progress)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 10)
		texts.add_child(bar)
		row.add_child(texts)
		var action := UIKit.button("DONE" if claimed else "+%d" % entry.coins, UIKit.ButtonKind.SECONDARY, 52)
		action.custom_minimum_size.x = 96
		action.disabled = not AppState.can_claim_achievement(entry.id)
		action.pressed.connect(_claim_achievement.bind(entry.id))
		row.add_child(action)
		card.add_child(row)
		_achievements_box.add_child(card)


func _build_dice() -> void:
	_clear(_dice_box)
	for style in Rewards.DICE_STYLES:
		var owned: bool = style.id in AppState.owned_dice
		var using: bool = style.id == AppState.dice_style
		var face := DiceFace.new()
		face.custom_minimum_size = Vector2(44, 44)
		face.value = 5
		_tint_face(face, style)
		_dice_box.add_child(_shop_tile("Dice_" + str(style.id), face, style, owned, using, _choose_dice.bind(str(style.id))))


func _build_boards() -> void:
	_clear(_boards_box)
	for entry in Rewards.BOARD_THEMES:
		var id := str(entry.id)
		_boards_box.add_child(_shop_tile("Board_" + id, BoardSwatch.new(id), entry, id in AppState.owned_boards, id == AppState.board_theme, _choose_board.bind(id), 176))


static func _shop_grid() -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	return grid


## Something to buy or use: its picture, name and price.
func _shop_tile(tile_name: String, picture: Control, entry: Dictionary, owned: bool, using: bool, action: Callable, height: int = 112) -> Button:
	var button := Button.new()
	button.name = tile_name
	button.custom_minimum_size = Vector2(0, height)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	var tile_style := UIKit.glass_style(20, 8)
	if using:
		tile_style.border_color = Palette.GOLD_TOP
		tile_style.border_width = 3.0
		tile_style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.35)
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		button.add_theme_stylebox_override(state, tile_style)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	var holder := CenterContainer.new()
	holder.add_child(picture)
	stack.add_child(holder)
	stack.add_child(UIKit.title(str(entry.title), 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	var price := "IN USE" if using else ("USE" if owned else "%d coins" % entry.price)
	stack.add_child(UIKit.label(price, 13, Color("ffe17a") if not owned else Color("d8eaff"), HORIZONTAL_ALIGNMENT_CENTER))
	button.add_child(stack)
	UIKit.ignore_mouse_recursive(stack)
	button.pressed.connect(action)
	return button


func _tint_face(face: DiceFace, style: Dictionary) -> void:
	face.face_color = Color(str(style.body))
	face.pip_color = Color(str(style.pip))


func _claim_daily() -> void:
	var amount := AppState.claim_daily()
	if amount > 0:
		AudioManager.play_win()
		show_toast("+%d coins! Day %d of your streak." % [amount, AppState.daily_streak])
	_refresh()


func _claim_achievement(achievement_id: String) -> void:
	var amount := AppState.claim_achievement(achievement_id)
	if amount > 0:
		AudioManager.play_win()
		show_toast("+%d coins for %s!" % [amount, Rewards.achievement(achievement_id).title])
	_refresh()


func _choose_dice(style_id: String) -> void:
	var style := Rewards.dice_style(style_id)
	var owned: bool = style_id in AppState.owned_dice
	if not AppState.buy_dice(style_id):
		show_toast("You need %d more coins for %s dice." % [int(style.price) - AppState.coins, style.title])
		return
	show_toast(("Now rolling %s dice." if owned else "Bought %s dice!") % style.title)
	_refresh()


func _choose_board(theme_id: String) -> void:
	var entry := Rewards.board_theme(theme_id)
	var owned: bool = theme_id in AppState.owned_boards
	if not AppState.use_board_theme(theme_id):
		show_toast("You need %d more coins for the %s board." % [int(entry.price) - AppState.coins, entry.title])
		return
	show_toast(("Now playing on the %s board." if owned else "Bought the %s board!") % entry.title)
	_refresh()


func _clear(box: Node) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func handle_back() -> void:
	SceneRouter.goto("home")
