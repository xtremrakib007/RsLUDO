class_name LeagueView
extends VBoxContainer
## The weekly league on the Ranks screen: your league, the time left, the prizes and your
## group's points, all from the server (server/src/league.js). Also the popup with last
## week's result.

const NAMES := ["Bronze", "Silver", "Gold", "Diamond"]
const COLORS := [Color("e09a5c"), Color("d7dee8"), Color("ffd65a"), Color("7fe3ff")]
const UP_COLOR := Color("7dffa8")
const DOWN_COLOR := Color("ff9d9d")


func _init() -> void:
	name = "LeagueView"
	add_theme_constant_override("separation", 12)


func show_league(data: Dictionary) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var tier := _tier(data.get("tier", 0))
	var entries: Array = data.get("entries", []) if data.get("entries") is Array else []
	add_child(_head(data, tier, entries))
	add_child(_prizes(data, tier))
	if not entries.is_empty():
		add_child(_group(data, tier, entries))


## The badges of the four leagues with yours lit, and what to do now.
func _head(data: Dictionary, tier: int, entries: Array) -> Control:
	var card := UIKit.card(Color("163563"), 20, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	var badges := HBoxContainer.new()
	badges.alignment = BoxContainer.ALIGNMENT_CENTER
	badges.add_theme_constant_override("separation", 14)
	for i in NAMES.size():
		var badge := LeagueBadge.new(COLORS[i], 86 if i == tier else 54)
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		badge.modulate.a = 1.0 if i == tier else 0.4
		badges.add_child(badge)
	box.add_child(badges)
	box.add_child(UIKit.title("%s League" % NAMES[tier], 30, COLORS[tier], HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label("Ends in %s" % time_text(int(data.get("ends_in_s", 0))), 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	if not bool(data.get("signed_in", false)):
		box.add_child(UIKit.label("Sign in to play in the league. Prizes then go to your account.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
		var sign_in := UIKit.button("SIGN IN", UIKit.ButtonKind.PRIMARY, 56)
		sign_in.name = "SignIn"
		sign_in.pressed.connect(SceneRouter.goto.bind("account"))
		box.add_child(sign_in)
		return card
	var hint := "Finish a quick online match to join this week's group."
	for entry in entries:
		if entry is Dictionary and bool(entry.get("me", false)):
			hint = "You are %s with %d points." % [MatchScreen.place_name(int(entry.get("place", 0))), int(entry.get("points", 0))]
			var missing := int(data.get("min_points", 0)) - int(entry.get("points", 0))
			if missing > 0:
				hint += " Win %d more to be in for the prizes." % missing
	box.add_child(UIKit.label(hint, 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var play := UIKit.button("PLAY ONLINE", UIKit.ButtonKind.PRIMARY, 56)
	play.name = "PlayLeague"
	play.pressed.connect(func() -> void:
		AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 2}
		SceneRouter.goto("play"))
	box.add_child(play)
	return card


func _prizes(data: Dictionary, tier: int) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var leagues: Array = data.get("leagues", []) if data.get("leagues") is Array else []
	var prizes: Array = leagues[tier].get("prizes", []) if tier < leagues.size() and leagues[tier] is Dictionary else []
	for i in prizes.size():
		var spot := VBoxContainer.new()
		spot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spot.add_child(UIKit.label(MatchScreen.place_name(i + 1), 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
		var coins := HBoxContainer.new()
		coins.alignment = BoxContainer.ALIGNMENT_CENTER
		coins.add_theme_constant_override("separation", 4)
		coins.add_child(UIKit.coin_icon(26))
		coins.add_child(UIKit.title(str(int(prizes[i])), 21, Palette.GOLD_TOP))
		spot.add_child(coins)
		row.add_child(spot)
	box.add_child(row)
	var text := "Points are the coins you win in quick matches and cups. Matches with friends' room codes do not count."
	if tier < NAMES.size() - 1:
		text += " The first %d move up to %s." % [int(data.get("up", 5)), NAMES[tier + 1]]
	if tier > 0:
		text += " In groups of %d or more, the last %d move down." % [int(data.get("down_from", 10)), int(data.get("down", 3))]
	box.add_child(UIKit.label(text, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	return card


func _group(data: Dictionary, tier: int, entries: Array) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)
	box.add_child(UIKit.label("YOUR GROUP", 13, Palette.TEXT_MUTED))
	for entry in entries:
		if entry is Dictionary:
			box.add_child(_entry_row(entry, move_of(entry, entries.size(), tier, data)))
	return card


## 1 when this place moves up as things stand, -1 when it moves down, otherwise 0.
static func move_of(entry: Dictionary, size: int, tier: int, data: Dictionary) -> int:
	var place := int(entry.get("place", 0))
	if place <= int(data.get("up", 5)) and int(entry.get("points", 0)) >= int(data.get("min_points", 100)):
		return 1 if tier < NAMES.size() - 1 else 0
	if tier > 0 and size >= int(data.get("down_from", 10)) and place > size - int(data.get("down", 3)):
		return -1
	return 0


static func _entry_row(entry: Dictionary, move: int) -> Control:
	var mine := bool(entry.get("me", false))
	var place := int(entry.get("place", 0))
	var panel := PanelContainer.new()
	panel.name = "LeagueEntry%d" % place
	panel.add_theme_stylebox_override("panel", UIKit.flat_style(Color(Palette.ACCENT, 0.16) if mine else Color(1, 1, 1, 0.04), 14, Color(Palette.ACCENT, 0.7) if mine else Color(0, 0, 0, 0), 2 if mine else 0, 10))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)
	var rank := UIKit.title(str(place), 22, [COLORS[2], COLORS[1], COLORS[0]][place - 1] if place >= 1 and place <= 3 else Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	rank.custom_minimum_size = Vector2(44, 0)
	row.add_child(rank)
	var who := UIKit.title(str(entry.get("display_name", "Player")) + ("  (you)" if mine else ""), 18, Palette.ACCENT if mine else Palette.TEXT)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.clip_text = true
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(who)
	if move != 0:
		row.add_child(UIKit.label("UP" if move > 0 else "DOWN", 13, UP_COLOR if move > 0 else DOWN_COLOR))
	row.add_child(UIKit.title(str(int(entry.get("points", 0))), 19, Palette.GOLD_TOP))
	return panel


static func time_text(seconds: int) -> String:
	if seconds >= 86400:
		return "%dd %dh" % [seconds / 86400, seconds % 86400 / 3600]
	if seconds >= 3600:
		return "%dh %dm" % [seconds / 3600, seconds % 3600 / 60]
	return "%d min" % maxi(1, seconds / 60)


static func _tier(value: Variant) -> int:
	return clampi(int(value), 0, NAMES.size() - 1)


## Last week's result. The coins are already on their way to the player's coins.
static func result_popup(result: Dictionary) -> PopupCard:
	var tier := _tier(result.get("tier", 0))
	var next := _tier(result.get("new_tier", tier))
	var popup := PopupCard.new()
	popup.name = "LeagueResult"
	popup.box.add_child(UIKit.title("Last week's league", 30, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	var art := CenterContainer.new()
	art.add_child(LeagueBadge.new(COLORS[next], 120))
	popup.box.add_child(art)
	popup.box.add_child(UIKit.label("You finished %s of %d in the %s League." % [MatchScreen.place_name(int(result.get("place", 0))), int(result.get("players", 0)), NAMES[tier]], 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var coins := int(result.get("coins", 0))
	if coins > 0:
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_child(UIKit.coin_icon(38))
		row.add_child(UIKit.title("+%d coins" % coins, 27))
		popup.box.add_child(row)
	var text := "You stay in the %s League." % NAMES[next]
	if next > tier:
		text = "You move up to the %s League!" % NAMES[next]
	elif next < tier:
		text = "You are in the %s League now. Win your way back!" % NAMES[next]
	popup.box.add_child(UIKit.title(text, 21, UP_COLOR if next > tier else Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	(popup.box.get_child(-1) as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	popup.add_button("SEE THIS WEEK", UIKit.ButtonKind.PRIMARY, func() -> void:
		popup.close()
		SceneRouter.goto("leaderboard")).name = "SeeLeague"
	popup.add_button("CLOSE", UIKit.ButtonKind.GHOST, popup.close).name = "Close"
	return popup
