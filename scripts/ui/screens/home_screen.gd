extends HubScreen
## Home in a game-lobby layout: the player and coins on top, small side buttons with
## counts around a sliding banner, two big 2 PLAYERS and 4 PLAYERS tiles, a row of
## smaller ways to play, and a menu bar fixed to the bottom of the screen.

const EXIT_CONFIRM_MS := 2000
var _last_back_ms: int = -EXIT_CONFIRM_MS
var _name_label: Label
var _account_label: Label
## Holds the "Continue your game" card when an unfinished offline match is saved.
var _continue_box: VBoxContainer
var _coins_button: Button
var _daily_button: Button
var _friends_button: Button
var _carousel: HomeCarousel
## The daily bonus popup, while it is open.
var _daily_layer: Control
## The test APK's "new version ready" popup, while it is open.
var _update_popup: UpdatePopup
var _tutorial_offer: PopupCard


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
	add_nav("home")
	OnlineService.account_changed.connect(_on_account_changed)
	OnlineService.cloud_synced.connect(_on_cloud_synced)
	if AppState.should_offer_tutorial():
		_offer_tutorial()
	else:
		_offer_daily_bonus()
	AppUpdates.changed.connect(offer_update)
	offer_update()
	LiveSettings.changed.connect(_on_live_settings)
	_offer_play_update()
	_show_league_result()


func _offer_daily_bonus() -> void:
	if AppState.has_profile() and AppState.can_claim_daily() and not AppState.daily_prompt_shown:
		AppState.daily_prompt_shown = true
		show_daily_bonus()


## New players can learn Ludo on a real board first. Asked once; the daily bonus comes after.
func _offer_tutorial() -> void:
	var popup := PopupCard.new()
	popup.name = "TutorialOffer"
	popup.box.add_child(UIKit.title("New to Ludo?", 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	var pawns := HBoxContainer.new()
	pawns.alignment = BoxContainer.ALIGNMENT_CENTER
	for seat in BoardLayout.SEAT_COUNT:
		var pawn := PawnPreview.new(seat)
		pawn.custom_minimum_size = Vector2(72, 88)
		pawns.add_child(pawn)
	popup.box.add_child(pawns)
	popup.box.add_child(UIKit.label("Learn on a real board in one minute and get %d coins." % Rewards.TUTORIAL_COINS, 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	popup.add_button("SHOW ME HOW", UIKit.ButtonKind.PRIMARY, SceneRouter.goto.bind("tutorial")).name = "StartLesson"
	popup.add_button("I KNOW LUDO", UIKit.ButtonKind.GHOST, popup.close).name = "SkipLesson"
	popup.closed.connect(func() -> void:
		AppState.skip_tutorial()
		_offer_daily_bonus())
	_tutorial_offer = popup
	add_child(popup)


## The admin changed something: show it in the banner and on the badges.
func _on_live_settings() -> void:
	if is_instance_valid(_carousel):
		var row := _carousel.get_parent()
		var fresh := HomeCarousel.new(_slides())
		row.add_child(fresh)
		row.move_child(fresh, _carousel.get_index())
		row.remove_child(_carousel)
		_carousel.queue_free()
		_carousel = fresh
	_offer_play_update()


## Players with an old version from Google Play are asked to update, once per launch.
func _offer_play_update() -> void:
	if LiveSettings.should_offer_update() and not is_instance_valid(_daily_layer) and not is_instance_valid(_tutorial_offer):
		add_child(LiveSettings.update_popup())


func _on_account_changed(_account: Dictionary) -> void:
	_refresh_identity()
	# After this message is handled, so the prize coins are in the pill too.
	_show_league_result.call_deferred()


## Last week's league place and prize, once, when no other popup is open.
func _show_league_result() -> void:
	if not is_inside_tree() or is_instance_valid(_daily_layer) or is_instance_valid(_tutorial_offer):
		return
	var result := OnlineService.take_league_result()
	if result.is_empty():
		return
	LobbyKit.set_coin_pill(_coins_button, AppState.coins)
	add_child(LeagueView.result_popup(result))
	if int(result.get("coins", 0)) > 0 or int(result.get("new_tier", 0)) > int(result.get("tier", 0)):
		AudioManager.play_win()


func _on_cloud_synced(_changed: bool) -> void:
	# Someone who has played before signed in on a new phone.
	if is_instance_valid(_tutorial_offer) and not AppState.should_offer_tutorial():
		_tutorial_offer.close()
	_refresh_continue()
	# The account's coins, with any prizes that were waiting.
	LobbyKit.set_coin_pill(_coins_button, AppState.coins)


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
	var avatar := PawnPreview.new(AppState.avatar_seat, AppState.token_look)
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
	_carousel = HomeCarousel.new(_slides())
	row.add_child(_carousel)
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
	var bangla: Array = []
	if Language.current == "en":
		bangla = [{"title": "NEW: BANGLA", "text": "RS Ludo now speaks Bangla. Choose it in Settings.", "icon": GameIcon.Kind.STAR, "tint": Color("0f7a55"), "action": SceneRouter.goto.bind("settings")}]
	return LiveSettings.slides() + bangla + [
		{"title": "NEW: WEEKLY LEAGUE", "text": "Win online matches, climb your group and get coins every Monday.", "icon": GameIcon.Kind.PODIUM, "tint": Color("b3561b"), "action": SceneRouter.goto.bind("leaderboard")},
		{"title": "NEW: SNAKES ONLINE", "text": "Snakes & Ladders with friends or random players, with chat and voice.", "icon": GameIcon.Kind.SNAKE, "tint": Color("2f9e5a"), "action": _open_snakes},
		{"title": "NEW: 5 AND 6 PLAYERS", "text": "A six-sided board with two new colours. Online, with friends or on this phone.", "icon": GameIcon.Kind.DICE, "tint": Color("8a3fc4"), "action": _open_six},
		{"title": str(info.title).to_upper(), "text": event_text, "icon": GameIcon.Kind.STAR, "tint": Color("2a5fb0"), "action": SceneRouter.goto.bind("events")},
		{"title": "CUPS", "text": "Join a cup for coin prizes, or watch cup matches live.", "icon": GameIcon.Kind.TROPHY, "tint": Color("9a6516"), "action": SceneRouter.goto.bind("tournaments")},
		{"title": "TEAM UP WITH A FRIEND", "text": "Send your friend a team link, then play 2 vs 2 online together.", "icon": GameIcon.Kind.PEOPLE, "tint": Color("14857c"), "action": _open_party},
		{"title": "DAILY MISSIONS", "text": "Three new goals every day, and extra coins for doing them all.", "icon": GameIcon.Kind.STAR, "tint": Color("2a7fb0"), "action": SceneRouter.goto.bind("rewards")},
		{"title": "NEW BOARDS", "text": "Spend your coins on board themes, dice and tokens in Rewards.", "icon": GameIcon.Kind.DICE, "tint": Color("7a3fa0"), "action": SceneRouter.goto.bind("rewards")},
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
	var two := LobbyKit.play_tile("TwoPlayers", "2 PLAYERS", "Online", Color("f2a41f"), PlayTileArt.new("2", [0, 2], 1), 270)
	two.pressed.connect(_open_play.bind(PlayChoices.ONLINE, 2))
	row.add_child(two)
	var four := LobbyKit.play_tile("FourPlayers", "4 PLAYERS", "Online", Color("5b4fd6"), PlayTileArt.new("4", [0, 1, 2, 3], 2), 270)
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
	var friends := LobbyKit.play_tile("PlayWithFriends", "PLAY WITH\nFRIENDS", "", Color("c9416a"), PlayTileArt.new("", [0, 1], 0, GameIcon.Kind.HEART), 180, 17)
	friends.pressed.connect(_open_play.bind(PlayChoices.FRIENDS, 4))
	row.add_child(friends)
	var team := LobbyKit.play_tile("TeamUpFriends", "TEAM UP\nWITH A FRIEND", "", Color("17968c"), PlayTileArt.new("", [0, 1, 2, 3], 0, GameIcon.Kind.PEOPLE), 180, 17)
	team.pressed.connect(_open_party)
	row.add_child(team)
	var local := LobbyKit.play_tile("PassAndPlay", "PASS &\nPLAY", "", Color("2f9e5a"), PlayTileArt.new("", [0, 3], 0, GameIcon.Kind.DICE), 180, 17)
	local.pressed.connect(_open_play.bind(PlayChoices.OFFLINE, 4))
	row.add_child(local)
	return row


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


## Quick, because Classic with six is a very long match.
func _open_snakes() -> void:
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 2, "variation": PlayChoices.SNAKE}
	SceneRouter.goto("play")


func _open_six() -> void:
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 6, "variation": PlayChoices.QUICK}
	SceneRouter.goto("play")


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
	box.add_child(UIKit.label("Day %d of your streak. Come back every day for bigger bonuses, up to %d coins on day 7." % [posmod(streak - 1, Rewards.daily_table.size()) + 1, Rewards.daily_table[-1]], 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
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
	_offer_play_update()
	_show_league_result()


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
	if Reminders.should_offer():
		_offer_reminders()


## Asks once whether the phone may remind the player, right after a bonus was claimed.
func _offer_reminders() -> void:
	var popup := PopupCard.new()
	popup.name = "ReminderOffer"
	popup.box.add_child(UIKit.title("Keep your streak?", 30, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	popup.box.add_child(UIKit.label("We can remind you in the evening when your daily bonus is waiting. One reminder a day at most, and you can turn it off in Settings.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var yes := UIKit.button("REMIND ME", UIKit.ButtonKind.PRIMARY, 60)
	yes.name = "RemindMe"
	yes.pressed.connect(func() -> void:
		Reminders.turn_on()
		popup.close())
	popup.box.add_child(yes)
	var no := UIKit.button("NO THANKS", UIKit.ButtonKind.GHOST, 50)
	no.name = "NoThanks"
	no.pressed.connect(func() -> void:
		Reminders.not_now()
		popup.close())
	popup.box.add_child(no)
	add_child(popup)
