extends BaseScreen
## Premium game-style home screen with an entry point to the online room service.

const EXIT_CONFIRM_MS := 2000
var _last_back_ms: int = -EXIT_CONFIRM_MS
var _name_label: Label
var _account_label: Label
## Holds the "Continue your game" card when an unfinished offline match is saved.
var _continue_box: VBoxContainer
var _coins_button: Button
var _rewards_label: Label
## The daily bonus popup, while it is open.
var _daily_layer: Control
## The test APK's "new version ready" popup, while it is open.
var _update_popup: UpdatePopup


func build() -> void:
	content.add_theme_constant_override("separation", 18)
	content.add_child(_top_bar())
	_continue_box = VBoxContainer.new()
	content.add_child(_continue_box)
	_refresh_continue()
	content.add_child(_hero_panel())
	content.add_child(_section_title("PLAY WITH FRIENDS"))
	var social := GridContainer.new()
	social.columns = 3
	social.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	social.add_theme_constant_override("h_separation", 10)
	social.add_theme_constant_override("v_separation", 10)
	social.add_child(_feature_tile(GameIcon.Kind.GLOBE, "ONLINE", "Play worldwide", Color("2586e8")))
	social.add_child(_feature_tile("⚔", "TEAM UP", "Classic 2 vs 2", Color("17a7a0")))
	social.add_child(_feature_tile("❤", "FRIENDS", "Invite by room code", Color("d94d70")))
	content.add_child(social)

	content.add_child(_section_title("CHOOSE YOUR GAME"))
	var games := GridContainer.new()
	games.columns = 2
	games.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	games.add_theme_constant_override("h_separation", 12)
	games.add_theme_constant_override("v_separation", 12)
	games.add_child(_game_tile(GameIcon.Kind.DICE, "CLASSIC LUDO", "Pass & play", Color("2478d5"), ClassicMode.ID))
	games.add_child(_game_tile(GameIcon.Kind.SNAKE, "SNAKE LUDO", "Play locally", Color("199c69"), SnakesLaddersMode.ID))
	content.add_child(games)

	content.add_child(_section_title("MORE TO EXPLORE"))
	var more := GridContainer.new()
	more.columns = 2
	more.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.add_theme_constant_override("h_separation", 10)
	more.add_theme_constant_override("v_separation", 10)
	more.add_child(_feature_tile(GameIcon.Kind.TROPHY, "TOURNAMENT", "Cups & live games", Color("b57a18")))
	more.add_child(_feature_tile(GameIcon.Kind.GIFT, "REWARDS", _rewards_subtitle(), Color("a64caa")))
	more.add_child(_feature_tile(GameIcon.Kind.STAR, "EVENTS", str(AppState.current_event().event.title), Color("287b9e")))
	more.add_child(_feature_tile(GameIcon.Kind.TROPHY, "LEADERBOARD", "Your rank online", Color("c2483b")))
	content.add_child(more)

	var footer := GridContainer.new()
	footer.columns = 3
	footer.add_theme_constant_override("h_separation", 10)
	footer.add_theme_constant_override("v_separation", 10)
	for item in ["Profile", "History", "Settings", "Rules", "About"]:
		var button := UIKit.button(item, UIKit.ButtonKind.SECONDARY, 54)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 15)
		button.pressed.connect(SceneRouter.goto.bind(item.to_lower()))
		footer.add_child(button)
	content.add_child(footer)
	OnlineService.account_changed.connect(_on_account_changed)
	OnlineService.cloud_synced.connect(_on_cloud_synced)
	if AppState.has_profile() and AppState.can_claim_daily() and not AppState.daily_prompt_shown:
		AppState.daily_prompt_shown = true
		show_daily_bonus()
	AppUpdates.changed.connect(offer_update)
	offer_update()


func _on_account_changed(_account: Dictionary) -> void:
	_refresh_identity()


func _on_cloud_synced(_changed: bool) -> void:
	_refresh_continue()


## Shows the saved offline match, if any, with a button to carry on playing it.
func _refresh_continue() -> void:
	for child in _continue_box.get_children():
		child.queue_free()
	if not AppState.has_saved_match():
		return
	var panel := PanelContainer.new()
	var resume_style := GlossStyle.make(Color("2a3f8f"), Color("1a2763"), 24, 14)
	resume_style.border_color = Color(Palette.GOLD_TOP, 0.65)
	resume_style.border_width = 2.0
	resume_style.gloss = 0.10
	resume_style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.22)
	resume_style.shadow_size = 14.0
	panel.add_theme_stylebox_override("panel", resume_style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	panel.add_child(row)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.add_child(UIKit.title("Continue your game", 21, Palette.GOLD_TOP))
	texts.add_child(UIKit.label(MatchSave.describe(AppState.saved_match), 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	row.add_child(texts)
	var resume := UIKit.button("CONTINUE", UIKit.ButtonKind.PRIMARY, 58)
	resume.custom_minimum_size.x = 150
	resume.pressed.connect(func() -> void: AppState.continue_saved_match())
	row.add_child(resume)
	_continue_box.add_child(panel)


func _rewards_subtitle() -> String:
	if AppState.can_claim_daily():
		return "Daily bonus ready!"
	var ready := AppState.claimable_count()
	return "%d to claim!" % ready if ready > 0 else "%d coins" % AppState.coins


func _refresh_identity() -> void:
	if _name_label == null:
		return
	_name_label.text = AppState.player_name()
	_account_label.text = "Signed in - progress saved to your account" if OnlineService.is_signed_in() else "Ready for a match?"


func _top_bar() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIKit.glass_style(26, 12))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	panel.add_child(row)
	var avatar := PawnPreview.new(AppState.avatar_seat)
	avatar.custom_minimum_size = Vector2(54, 58)
	row.add_child(avatar)
	var identity := VBoxContainer.new()
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	identity.alignment = BoxContainer.ALIGNMENT_CENTER
	_name_label = UIKit.title("", 22)
	_name_label.clip_text = true
	_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	identity.add_child(_name_label)
	_account_label = UIKit.label("", 15, Palette.TEXT_MUTED)
	identity.add_child(_account_label)
	_refresh_identity()
	row.add_child(identity)
	var coins := UIKit.button(str(AppState.coins), UIKit.ButtonKind.SECONDARY, 54)
	_coins_button = coins
	coins.icon = UIKit.coin_texture(26)
	coins.add_theme_font_size_override("font_size", 17)
	coins.pressed.connect(SceneRouter.goto.bind("rewards"))
	row.add_child(coins)
	var settings := UIKit.button("⚙", UIKit.ButtonKind.SECONDARY, 54)
	settings.custom_minimum_size.x = 54
	settings.pressed.connect(SceneRouter.goto.bind("settings"))
	row.add_child(settings)
	return panel


func _hero_panel() -> Control:
	var panel := PanelContainer.new()
	var hero_style := GlossStyle.make(Color("3a3fb8"), Color("16246a"), 32, 22)
	hero_style.border_color = Color(Palette.GOLD_TOP, 0.55)
	hero_style.border_width = 2.0
	hero_style.gloss = 0.14
	hero_style.shadow_color = Color(Palette.BG_GLOW, 0.35)
	hero_style.shadow_size = 18.0
	hero_style.shadow_offset = Vector2(0, 10)
	panel.add_theme_stylebox_override("panel", hero_style)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 4)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(stack)
	var logo := UIKit.title("RS LUDO", 44, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	var logo_font := UIKit.variable_font(UIKit.TITLE_FONT_PATH, 650)
	logo_font.spacing_glyph = 6
	logo.add_theme_font_override("font", logo_font)
	logo.add_theme_color_override("font_shadow_color", Color("6b3a05"))
	logo.add_theme_constant_override("shadow_offset_y", 4)
	stack.add_child(logo)
	stack.add_child(UIKit.section_label("Roll the dice. Rule the board."))
	(stack.get_child(stack.get_child_count() - 1) as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# The board art stands in slowly turning rays of light.
	var art_box := Control.new()
	art_box.custom_minimum_size = Vector2(0, 190)
	art_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	art_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var glow := Fx.rays(Color(1.0, 0.88, 0.5, 0.26), 14)
	glow.reach_factor = 1.2
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art_box.add_child(glow)
	var art := ModeArt.new(ClassicMode.ID)
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art_box.add_child(art)
	stack.add_child(art_box)
	stack.add_child(UIKit.title("LET THE FUN BEGIN!", 21, Color("fff1b5"), HORIZONTAL_ALIGNMENT_CENTER))
	# Twinkles over the hero, and the board art gently breathing.
	var sparkles := Fx.add_sparkles(panel, 12)
	if sparkles != null:
		# A panel lays its children over each other; keep the twinkles out of the way of taps.
		sparkles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	(func() -> void: Fx.breathe(art, 1.035, 3.2)).call_deferred()
	return panel


func _section_title(value: String) -> Control:
	var l := UIKit.section_label(value)
	l.add_theme_font_size_override("font_size", 19)
	return l


## Raised, glossy tile in the tile's own colour.
func _style_tile(button: Button, tint: Color, radius: int) -> void:
	var normal := UIKit.raised_style(tint, radius, false, 10)
	var pressed := UIKit.raised_style(tint, radius, true, 10)
	for style in [normal, pressed]:
		style.border_color = Color(1, 1, 1, 0.28)
		style.gloss = 0.20
		# A soft glow in the tile's own colour under it.
		style.shadow_color = Color(tint.lightened(0.1), 0.28)
		style.shadow_size = 12.0
	UIKit.style_raised_button(button, normal, pressed)
	# Every tile catches the light now and then, each at its own moment.
	Fx.add_shine(button, radius, randf_range(5.5, 8.0), 0.22)
	UIKit.add_press_feedback(button)


## A drawn GameIcon (for kinds) or a font symbol (for text such as "⚔").
func _tile_icon(icon: Variant, icon_size: int) -> Control:
	if icon is int:
		var holder := CenterContainer.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.add_child(GameIcon.new(icon, icon_size))
		return holder
	return UIKit.title(str(icon), icon_size - 2, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _feature_tile(emoji: Variant, title_text: String, subtitle: String, tint: Color) -> Control:
	var button := Button.new()
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0, 124)
	button.focus_mode = Control.FOCUS_NONE
	_style_tile(button, tint.darkened(0.08), 22)
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 2)
	button.add_child(stack)
	stack.add_child(_tile_icon(emoji, 32))
	stack.add_child(UIKit.title(title_text, 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	var subtitle_label := UIKit.label(subtitle, 12, Color(1, 1, 1, 0.82), HORIZONTAL_ALIGNMENT_CENTER)
	stack.add_child(subtitle_label)
	if title_text == "REWARDS":
		_rewards_label = subtitle_label
	if title_text in ["ONLINE", "FRIENDS"]:
		button.pressed.connect(SceneRouter.goto.bind("online"))
	elif title_text == "TEAM UP":
		button.pressed.connect(_open_team_up)
	elif title_text == "TOURNAMENT":
		button.pressed.connect(SceneRouter.goto.bind("tournaments"))
	elif title_text == "REWARDS":
		button.pressed.connect(SceneRouter.goto.bind("rewards"))
	elif title_text == "EVENTS":
		button.pressed.connect(SceneRouter.goto.bind("events"))
	elif title_text == "LEADERBOARD":
		button.pressed.connect(SceneRouter.goto.bind("leaderboard"))
	return button


func _game_tile(emoji: Variant, title_text: String, subtitle: String, tint: Color, mode_id: String) -> Control:
	var button := Button.new()
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0, 160)
	button.focus_mode = Control.FOCUS_NONE
	_style_tile(button, tint.darkened(0.12), 26)
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 3)
	button.add_child(stack)
	var icon := _tile_icon(emoji, 46)
	stack.add_child(icon)
	# The game's icon rocks gently, inviting a tap.
	(func() -> void: Fx.sway(icon, 6.0, 2.6 + randf() * 0.6)).call_deferred()
	stack.add_child(UIKit.title(title_text, 20, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	stack.add_child(UIKit.label(subtitle, 13, Color(1, 1, 1, 0.82), HORIZONTAL_ALIGNMENT_CENTER))
	button.pressed.connect(_open_mode.bind(mode_id))
	return button


## Team Up is Classic Ludo played 2 vs 2: opens Classic with Team Up already on.
func _open_team_up() -> void:
	_open_mode(ClassicMode.ID, true)


func _open_mode(mode_id: String, team_up: bool = false) -> void:
	AppState.pending_mode_id = mode_id
	AppState.pending_team_mode = team_up
	SceneRouter.goto("player_select")


func handle_back() -> void:
	if is_instance_valid(_update_popup):
		_update_popup.dismiss()
		return
	if is_instance_valid(_daily_layer):
		close_daily_bonus()
		return
	var now := Time.get_ticks_msec()
	if now - _last_back_ms < EXIT_CONFIRM_MS:
		get_tree().quit()
		return
	_last_back_ms = now
	show_toast("Press back again to exit.")


## Shows the test APK's "new version ready" popup when there is one, after the
## daily bonus popup. Home is never up during a match, so this never interrupts one.
func offer_update() -> void:
	if is_instance_valid(_update_popup) or not AppUpdates.should_offer():
		return
	if is_instance_valid(_daily_layer):
		_daily_layer.tree_exited.connect(offer_update, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		return
	_update_popup = UpdatePopup.new()
	add_child(_update_popup)


# --- Daily bonus popup ------------------------------------------------------------

## Offers today's daily bonus on top of the home screen (once per app start).
func show_daily_bonus() -> void:
	if is_instance_valid(_daily_layer) or not AppState.can_claim_daily():
		return
	_daily_layer = Control.new()
	_daily_layer.name = "DailyBonus"
	_daily_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_daily_layer)
	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_daily_layer.add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_daily_layer.add_child(centre)
	var panel := UIKit.card(Color("12286a"), 30, 26)
	var style: GlossStyle = panel.get_theme_stylebox("panel")
	style.border_color = Color(Palette.GOLD_TOP, 0.8)
	style.border_width = 3.0
	panel.custom_minimum_size = Vector2(minf(520.0, size.x - 40.0) if size.x > 100.0 else 520.0, 0)
	centre.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)
	var streak := Rewards.next_streak(AppState.daily_last_day, AppState.daily_streak, Rewards.today())
	var title := UIKit.title("Daily bonus", 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	title.add_theme_color_override("font_outline_color", Color("5a3200"))
	title.add_theme_constant_override("outline_size", 6)
	box.add_child(title)
	var art := CenterContainer.new()
	# The gift sits in turning rays of light, rocking as if it wants to be opened.
	var gift_rays := Fx.rays(Color(1.0, 0.86, 0.45, 0.30), 12)
	gift_rays.custom_minimum_size = Vector2(150, 130)
	gift_rays.reach_factor = 0.85
	art.add_child(gift_rays)
	var gift := GameIcon.new(GameIcon.Kind.GIFT, 96)
	art.add_child(gift)
	box.add_child(art)
	(func() -> void: Fx.sway(gift, 8.0, 1.2)).call_deferred()
	box.add_child(UIKit.label("Day %d of your streak. Come back every day for bigger bonuses, up to %d coins on day 7." % [posmod(streak - 1, Rewards.DAILY_COINS.size()) + 1, Rewards.DAILY_COINS[-1]], 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	var claim := UIKit.button("CLAIM %d COINS" % AppState.daily_bonus_preview(), UIKit.ButtonKind.PRIMARY, 62)
	claim.name = "ClaimDaily"
	claim.icon = UIKit.coin_texture(30)
	claim.pressed.connect(_claim_daily_bonus)
	box.add_child(claim)
	var later := UIKit.button("LATER", UIKit.ButtonKind.GHOST, 50)
	later.name = "Later"
	later.pressed.connect(close_daily_bonus)
	box.add_child(later)


func close_daily_bonus() -> void:
	if is_instance_valid(_daily_layer):
		_daily_layer.queue_free()
	_daily_layer = null


func _claim_daily_bonus() -> void:
	var amount := AppState.claim_daily()
	close_daily_bonus()
	if amount <= 0:
		return
	AudioManager.play_win()
	show_toast("+%d coins! Day %d of your streak." % [amount, AppState.daily_streak])
	if is_instance_valid(_coins_button):
		_coins_button.text = str(AppState.coins)
	if is_instance_valid(_rewards_label):
		_rewards_label.text = _rewards_subtitle()
