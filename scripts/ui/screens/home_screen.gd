extends BaseScreen
## Home in a game-lobby layout: the player and coins on top, small side buttons with
## counts around a sliding banner, two big 2 PLAYERS and 4 PLAYERS tiles, a row of
## smaller ways to play, and a menu bar fixed to the bottom of the screen.

const EXIT_CONFIRM_MS := 2000
## Height of the bottom menu bar before the screen's density scaling.
const NAV_HEIGHT := 118
var _last_back_ms: int = -EXIT_CONFIRM_MS
var _name_label: Label
var _account_label: Label
## Holds the "Continue your game" card when an unfinished offline match is saved.
var _continue_box: VBoxContainer
var _coins_button: Button
var _daily_button: Button
var _friends_button: Button
## The menu bar fixed to the bottom of the screen.
var _nav: PanelContainer
## The daily bonus popup, while it is open.
var _daily_layer: Control
## The test APK's "new version ready" popup, while it is open.
var _update_popup: UpdatePopup


func build() -> void:
	content.add_theme_constant_override("separation", 16)
	content.add_child(_top_bar())
	_continue_box = VBoxContainer.new()
	content.add_child(_continue_box)
	_refresh_continue()
	content.add_child(_middle_row())
	content.add_child(_logo())
	content.add_child(_main_tiles())
	content.add_child(_more_tiles())
	content.add_child(_links_row())
	_nav = LobbyKit.nav_bar(nav_items(), "home", _on_nav)
	_nav.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_nav.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_nav)
	_finish_nav.call_deferred()
	OnlineService.account_changed.connect(_on_account_changed)
	OnlineService.cloud_synced.connect(_on_cloud_synced)
	if AppState.has_profile() and AppState.can_claim_daily() and not AppState.daily_prompt_shown:
		AppState.daily_prompt_shown = true
		show_daily_bonus()
	AppUpdates.changed.connect(offer_update)
	offer_update()


## The bottom menu: Rewards, Ranks, Home, Cups and Profile, all screens the game has.
static func nav_items() -> Array:
	var rewards_count := AppState.claimable_count() + (1 if AppState.can_claim_daily() else 0)
	return [
		{"id": "rewards", "title": "REWARDS", "icon": GameIcon.Kind.GIFT, "badge": LobbyKit.count_text(rewards_count)},
		{"id": "leaderboard", "title": "RANKS", "icon": GameIcon.Kind.PODIUM},
		{"id": "home", "title": "HOME", "icon": GameIcon.Kind.HOME},
		{"id": "tournaments", "title": "CUPS", "icon": GameIcon.Kind.TROPHY},
		{"id": "profile", "title": "PROFILE", "icon": GameIcon.Kind.PERSON},
	]


func _on_nav(screen_id: String) -> void:
	SceneRouter.goto(screen_id)


## Scales the menu bar like the rest of the screen once the screen knows its size,
## then keeps the scrolling content clear of it.
func _finish_nav() -> void:
	if not is_instance_valid(_nav):
		return
	_apply_visual_density(_nav)
	_fit_layout()


func _bottom_reserve() -> int:
	return int(NAV_HEIGHT * _screen_density) if is_instance_valid(_nav) else 0


func _fills_screen() -> bool:
	return true


func _fit_layout() -> void:
	super._fit_layout()
	if is_instance_valid(_nav) and size.x > 0.0:
		# On wide screens the menu's buttons stay within the content column.
		var side := maxf(6.0, (size.x - _max_content_width()) * 0.5)
		var style := _nav.get_theme_stylebox("panel")
		style.content_margin_left = side
		style.content_margin_right = side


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


func _refresh_identity() -> void:
	if _name_label == null:
		return
	_name_label.text = AppState.player_name()
	_account_label.text = wins_text(AppState.games_won)


static func wins_text(wins: int) -> String:
	return "%d win%s" % [wins, "" if wins == 1 else "s"]


## The player (tap for the profile), the coin pill (tap for free coins and rewards) and settings.
func _top_bar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var me := Button.new()
	me.name = "Me"
	me.focus_mode = Control.FOCUS_NONE
	me.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	me.custom_minimum_size = Vector2(0, 76)
	var me_style := UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.5), 38, Color(Palette.GOLD_TOP, 0.3), 2, 0)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		me.add_theme_stylebox_override(state, me_style)
	me.pressed.connect(SceneRouter.goto.bind("profile"))
	UIKit.add_press_feedback(me)
	var me_row := HBoxContainer.new()
	me_row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	me_row.offset_left = 4
	me_row.offset_right = -10
	me_row.add_theme_constant_override("separation", 8)
	me_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	me.add_child(me_row)
	var ring := Control.new()
	ring.custom_minimum_size = Vector2(68, 68)
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.draw.connect(func() -> void:
		var c := ring.size * 0.5
		var r := minf(ring.size.x, ring.size.y) * 0.5
		ring.draw_circle(c, r, Palette.GOLD_LIP)
		ring.draw_circle(c, r * 0.9, Palette.GOLD_BOTTOM)
		ring.draw_circle(c, r * 0.8, Color("24397a"))
	)
	ring.clip_contents = true
	var avatar := PawnPreview.new(AppState.avatar_seat)
	avatar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	avatar.offset_top = 6
	ring.add_child(avatar)
	me_row.add_child(ring)
	var identity := VBoxContainer.new()
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	identity.alignment = BoxContainer.ALIGNMENT_CENTER
	identity.add_theme_constant_override("separation", 0)
	identity.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_name_label = UIKit.title("", 20)
	_name_label.clip_text = true
	_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	identity.add_child(_name_label)
	var wins_row := HBoxContainer.new()
	wins_row.add_theme_constant_override("separation", 4)
	wins_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wins_row.add_child(GameIcon.new(GameIcon.Kind.STAR, 20))
	_account_label = UIKit.label("", 15, Palette.GOLD_SOFT)
	wins_row.add_child(_account_label)
	identity.add_child(wins_row)
	me_row.add_child(identity)
	_refresh_identity()
	row.add_child(me)
	_coins_button = LobbyKit.coin_pill(AppState.coins, SceneRouter.goto.bind("rewards"))
	_coins_button.custom_minimum_size = Vector2(176, 62)
	row.add_child(_coins_button)
	var settings := Button.new()
	settings.name = "Settings"
	settings.focus_mode = Control.FOCUS_NONE
	settings.custom_minimum_size = Vector2(62, 62)
	var gear_style := UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.5), 31, Color(1, 1, 1, 0.18), 2, 0)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		settings.add_theme_stylebox_override(state, gear_style)
	settings.text = "⚙"
	settings.add_theme_font_size_override("font_size", 26)
	settings.add_theme_color_override("font_color", Palette.TEXT)
	settings.pressed.connect(SceneRouter.goto.bind("settings"))
	UIKit.add_press_feedback(settings)
	row.add_child(settings)
	return row


## Small buttons with counts on both sides of the sliding banner.
func _middle_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 12)
	if Ads.available():
		var video := LobbyKit.side_button(GameIcon.Kind.VIDEO, "FREE", Color("2f9e5a"), LobbyKit.count_text(Ads.free_videos_left()))
		video.name = "FreeCoins"
		video.pressed.connect(SceneRouter.goto.bind("rewards"))
		left.add_child(video)
	_daily_button = LobbyKit.side_button(GameIcon.Kind.GIFT, "DAILY", Color("b0459f"), "1" if AppState.can_claim_daily() else "")
	_daily_button.name = "DailyButton"
	_daily_button.pressed.connect(_on_daily_pressed)
	left.add_child(_daily_button)
	_friends_button = LobbyKit.side_button(GameIcon.Kind.PEOPLE, "FRIENDS", Color("14857c"), LobbyKit.count_text(OnlineService.friend_requests_waiting()))
	_friends_button.name = "Friends"
	_friends_button.pressed.connect(SceneRouter.goto.bind("friends"))
	OnlineService.friends_changed.connect(func() -> void:
		LobbyKit.set_badge(_friends_button.get_node("Badge") as Label, LobbyKit.count_text(OnlineService.friend_requests_waiting())))
	left.add_child(_friends_button)
	row.add_child(left)
	row.add_child(HomeCarousel.new(_slides()))
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 12)
	var event := LobbyKit.side_button(GameIcon.Kind.STAR, "EVENT", Color("2a7fb0"), "1" if AppState.can_claim_event() else "")
	event.name = "Event"
	event.pressed.connect(SceneRouter.goto.bind("events"))
	right.add_child(event)
	var online := LobbyKit.side_button(GameIcon.Kind.GLOBE, "ONLINE", Color("3a55c4"))
	online.name = "OnlineHub"
	online.pressed.connect(SceneRouter.goto.bind("online"))
	right.add_child(online)
	row.add_child(right)
	return row


## The banner's slides, each opening a part of the game that already exists.
func _slides() -> Array:
	var event := AppState.current_event()
	var info: Dictionary = event.event
	var event_text := "%s: %d of %d. %d day%s left." % [str(info.text), mini(int(event.progress), int(info.target)), int(info.target), int(event.days_left), "" if int(event.days_left) == 1 else "s"]
	if bool(event.claimed):
		event_text = "Done this week! A new event starts in %d day%s." % [int(event.days_left), "" if int(event.days_left) == 1 else "s"]
	return [
		{"title": str(info.title).to_upper(), "text": event_text, "icon": GameIcon.Kind.STAR, "tint": Color("2a5fb0"), "action": SceneRouter.goto.bind("events")},
		{"title": "CUPS", "text": "Join a cup for coin prizes, or watch cup matches live.", "icon": GameIcon.Kind.TROPHY, "tint": Color("9a6516"), "action": SceneRouter.goto.bind("tournaments")},
		{"title": "TEAM UP WITH A FRIEND", "text": "Send your friend a team link, then play 2 vs 2 online together.", "icon": GameIcon.Kind.PEOPLE, "tint": Color("14857c"), "action": _open_party},
		{"title": "NEW DICE", "text": "Spend your coins on new dice designs in Rewards.", "icon": GameIcon.Kind.DICE, "tint": Color("7a3fa0"), "action": SceneRouter.goto.bind("rewards")},
	]


## The game's name between the banner and the play tiles. It takes the spare height
## on tall screens, so the play tiles sit just above the menu bar.
func _logo() -> Control:
	var area := Control.new()
	area.name = "LogoArea"
	area.custom_minimum_size = Vector2(0, 120)
	area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if Fx.full():
		var glow := Fx.rays(Color(1.0, 0.88, 0.5, 0.12), 12)
		glow.reach_factor = 0.7
		glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		area.add_child(glow)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 0)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(box)
	var logo := UIKit.title("RS LUDO", 56, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	var logo_font := UIKit.variable_font(UIKit.TITLE_FONT_PATH, 650)
	logo_font.spacing_glyph = 6
	logo.add_theme_font_override("font", logo_font)
	logo.add_theme_color_override("font_shadow_color", Color("6b3a05"))
	logo.add_theme_constant_override("shadow_offset_y", 4)
	box.add_child(logo)
	var tagline := UIKit.section_label("Roll the dice. Rule the board.")
	tagline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(tagline)
	return area


## The two big tiles: 2 or 4 players online.
func _main_tiles() -> Control:
	var row := HBoxContainer.new()
	row.name = "MainTiles"
	row.add_theme_constant_override("separation", 14)
	# On tall screens the tiles grow a little into the spare height (the logo takes most).
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.size_flags_stretch_ratio = 0.6
	var two := _play_tile("TwoPlayers", "2 PLAYERS", "Online", Color("f2a41f"), PlayTileArt.new("2", [0, 2], 1), 270)
	two.pressed.connect(_open_play.bind(PlayChoices.ONLINE, 2))
	row.add_child(two)
	var four := _play_tile("FourPlayers", "4 PLAYERS", "Online", Color("5b4fd6"), PlayTileArt.new("4", [0, 1, 2, 3], 2), 270)
	four.pressed.connect(_open_play.bind(PlayChoices.ONLINE, 4))
	row.add_child(four)
	return row


## The smaller ways to play: a private room, Team Up with a friend online, and on this phone.
func _more_tiles() -> Control:
	var row := HBoxContainer.new()
	row.name = "MoreTiles"
	row.add_theme_constant_override("separation", 10)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.size_flags_stretch_ratio = 0.3
	var friends := _play_tile("PlayWithFriends", "PLAY WITH\nFRIENDS", "", Color("c9416a"), PlayTileArt.new("", [0, 1], 0, GameIcon.Kind.HEART), 180, 17)
	friends.pressed.connect(_open_play.bind(PlayChoices.FRIENDS, 4))
	row.add_child(friends)
	var team := _play_tile("TeamUpFriends", "TEAM UP\nWITH A FRIEND", "", Color("17968c"), PlayTileArt.new("", [0, 1, 2, 3], 0, GameIcon.Kind.PEOPLE), 180, 17)
	team.pressed.connect(_open_party)
	row.add_child(team)
	var local := _play_tile("PassAndPlay", "PASS &\nPLAY", "", Color("2f9e5a"), PlayTileArt.new("", [0, 3], 0, GameIcon.Kind.DICE), 180, 17)
	local.pressed.connect(_open_play.bind(PlayChoices.OFFLINE, 4))
	row.add_child(local)
	return row


## A raised, glossy play tile: the picture fills it, the title sits at the bottom.
func _play_tile(node_name: String, title_text: String, subtitle: String, tint: Color, art: PlayTileArt, height: int, title_size: int = 26) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0, height)
	var normal := UIKit.raised_style(tint, 24, false, 8)
	var pressed := UIKit.raised_style(tint, 24, true, 8)
	for style in [normal, pressed]:
		style.top_color = tint.lightened(0.12)
		style.bottom_color = tint.darkened(0.28)
		style.border_color = Color(1, 1, 1, 0.32)
		style.border_width = 2.0
		style.gloss = 0.18
		style.shadow_color = Color(tint, 0.3)
		style.shadow_size = 12.0
	UIKit.style_raised_button(button, normal, pressed)
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.offset_top = 6
	stack.offset_bottom = -12
	stack.add_theme_constant_override("separation", 0)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(stack)
	art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(art)
	var title := UIKit.title(title_text, title_size, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	title.add_theme_color_override("font_outline_color", tint.darkened(0.6))
	title.add_theme_constant_override("outline_size", 6)
	title.add_theme_constant_override("line_spacing", -4)
	stack.add_child(title)
	if not subtitle.is_empty():
		stack.add_child(UIKit.label(subtitle, 15, Color(1, 1, 1, 0.85), HORIZONTAL_ALIGNMENT_CENTER))
	# Each tile catches the light now and then, and its number or icon breathes gently.
	Fx.add_shine(button, 24, randf_range(5.5, 8.0), 0.2)
	UIKit.add_press_feedback(button)
	(func() -> void:
		var top := art.top_item()
		if top != null:
			Fx.breathe(top, 1.05, 2.6 + randf() * 0.6)
	).call_deferred()
	return button


## History, Rules and About, as quiet links under the tiles.
func _links_row() -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	for item in ["History", "Rules", "About"]:
		var button := UIKit.button(item, UIKit.ButtonKind.GHOST, 48)
		button.custom_minimum_size.x = 140
		button.add_theme_font_size_override("font_size", 15)
		button.pressed.connect(SceneRouter.goto.bind(item.to_lower()))
		row.add_child(button)
	return row


func _on_daily_pressed() -> void:
	if AppState.can_claim_daily():
		show_daily_bonus()
	else:
		SceneRouter.goto("rewards")


## Opens the play-mode picker for random players online, a private room, or this phone.
func _open_play(kind: String, count: int) -> void:
	AppState.pending_play = {"kind": kind, "count": count}
	SceneRouter.goto("play")


## Team Up with a friend: the online screen gets a team code to share.
func _open_party() -> void:
	AppState.pending_online_action = {"kind": "party"}
	SceneRouter.goto("online")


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
	LobbyKit.set_coin_pill(_coins_button, AppState.coins)
	if is_instance_valid(_daily_button):
		LobbyKit.set_badge(_daily_button.get_node("Badge") as Label, "")
	if is_instance_valid(_nav):
		var rewards_count := AppState.claimable_count()
		LobbyKit.set_badge(_nav.find_child("NavRewards", true, false).get_node("Badge") as Label, LobbyKit.count_text(rewards_count))
