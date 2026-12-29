extends BaseScreen
## Ranks: the weekly league, and the leaderboard of players ranked by the coins they have won in online matches,
## for everyone or just the players you have played with. The server counts the
## coins from match results, so ranks cannot be changed from the app.

const MEDAL_COLORS := [Color("ffd65a"), Color("d7dee8"), Color("e09a5c")]
const SCOPES := {"league": "LEAGUE", "all": "EVERYONE", "friends": "PLAYED WITH"}

var scope := "league"
var _status: Label
var _tabs: Dictionary = {}
var _me_box: VBoxContainer
var _list_box: VBoxContainer
var _league: LeagueView
## Everything of the leaderboard tabs, hidden on the league tab.
var _board_parts: Array[Control] = []


func build() -> void:
	add_header("Ranks")
	var intro := UIKit.label("Win online matches to earn coins and climb the ranks: 100 for a win, 40 for 2nd, 20 for 3rd, 10 for playing to the end. Matches with bots pay half and add no wins.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 10)
	for id in SCOPES:
		var tab := UIKit.button(SCOPES[id], UIKit.ButtonKind.SECONDARY, 54)
		tab.name = "Tab_" + id
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.pressed.connect(select_scope.bind(id))
		tabs.add_child(tab)
		_tabs[id] = tab
	content.add_child(tabs)
	content.add_child(intro)

	var me_card := UIKit.card(Color("163563"), 20, 14)
	_me_box = VBoxContainer.new()
	_me_box.add_theme_constant_override("separation", 8)
	me_card.add_child(_me_box)
	content.add_child(me_card)

	_status = UIKit.label("", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	var list_card := UIKit.card(Palette.PANEL, 20, 14)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 6)
	list_card.add_child(_list_box)
	content.add_child(list_card)
	_league = LeagueView.new()
	content.add_child(_league)
	_board_parts = [intro, me_card, list_card]
	_show_parts()

	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _request())
	_style_tabs()
	_render_me(null, 0)
	_render_entries([])
	if OnlineService.is_connected_to_server():
		_request()
	elif OnlineService.ensure_connected():
		_status.text = "Connecting to the online server..."
	else:
		_status.text = "Set the server address on the Online screen to see the leaderboard."


func select_scope(id: String) -> void:
	if not SCOPES.has(id):
		return
	scope = id
	_style_tabs()
	_show_parts()
	_render_entries([])
	_request()


func _show_parts() -> void:
	for part in _board_parts:
		part.visible = scope != "league"
	_league.visible = scope == "league"


func _style_tabs() -> void:
	for id in _tabs:
		var tab: Button = _tabs[id]
		var on: bool = id == scope
		if on:
			UIKit.style_raised_button(tab, UIKit.gold_style(22, false, 12), UIKit.gold_style(22, true, 12))
			tab.add_theme_color_override("font_color", Palette.TEXT_DARK)
			tab.add_theme_color_override("font_hover_color", Palette.TEXT_DARK)
			tab.add_theme_color_override("font_pressed_color", Palette.TEXT_DARK)
		else:
			UIKit.style_raised_button(tab, UIKit.raised_style(Palette.BUTTON_BOTTOM, 22, false, 12), UIKit.raised_style(Palette.BUTTON_BOTTOM, 22, true, 12))
			tab.add_theme_color_override("font_color", Palette.TEXT)
			tab.add_theme_color_override("font_hover_color", Palette.TEXT)
			tab.add_theme_color_override("font_pressed_color", Palette.TEXT)


func _request() -> void:
	if not OnlineService.is_connected_to_server():
		_status.text = "Not connected to the online server."
		return
	if scope == "friends" and not OnlineService.is_signed_in():
		_status.text = ""
		_render_entries([])
		return
	_status.text = "Loading..."
	if scope == "league":
		OnlineService.request_league()
		return
	OnlineService.request_leaderboard(scope)


func _on_connection_changed(connected: bool, detail: String) -> void:
	_status.text = detail
	if connected:
		_request()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"LEAGUE":
			if scope == "league":
				_status.text = ""
				_league.show_league(message)
				_apply_visual_density(_league)
		"LEADERBOARD":
			# Older servers send no scope: that list is everyone.
			if str(message.get("scope", "all")) != scope:
				return
			_status.text = ""
			_render_me(message.get("me"), int(message.get("total", 0)))
			_render_entries(message.get("entries", []))
		"ERROR":
			# A server from before the league has only the leaderboard.
			if scope == "league" and str(message.get("reason", "")) == "UNKNOWN_COMMAND":
				select_scope("all")
			elif str(message.get("request", "")) in ["LEADERBOARD", "LEAGUE"]:
				_status.text = OnlineService.error_text(message)


## Your rank card: your place and coins, or how to get on the board.
func _render_me(me: Variant, total: int) -> void:
	_clear(_me_box)
	_me_box.add_child(UIKit.label("YOUR RANK", 13, Palette.TEXT_MUTED))
	if not OnlineService.is_signed_in():
		_me_box.add_child(UIKit.label("Sign in to get a rank. Your online coins then count on every device.", 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		var sign_in := UIKit.button("SIGN IN", UIKit.ButtonKind.PRIMARY, 54)
		sign_in.name = "SignIn"
		sign_in.pressed.connect(SceneRouter.goto.bind("account"))
		_me_box.add_child(sign_in)
		return
	if not me is Dictionary:
		_me_box.add_child(UIKit.label("Finish an online match to get your rank.", 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var rank := UIKit.title("#%d" % int(me.get("rank", 0)), 34, Palette.GOLD_TOP)
	row.add_child(rank)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_child(UIKit.title(str(me.get("display_name", "You")), 20))
	var of_text := ("of %d players" % total) if scope == "all" else ("of %d you've played with" % maxi(total - 1, 0))
	texts.add_child(UIKit.label(of_text, 14, Palette.TEXT_MUTED))
	row.add_child(texts)
	row.add_child(_coins_label(int(me.get("coins_won", 0)), 20))
	_me_box.add_child(row)


func _render_entries(entries: Array) -> void:
	_clear(_list_box)
	if entries.is_empty():
		var text := "No ranked players yet. Signed-in players appear here after their first online match."
		if scope == "friends":
			text = "Players you finish an online match with show up here." if OnlineService.is_signed_in() else "Sign in to see how you rank against the players you've played with."
		_list_box.add_child(UIKit.label(text, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		return
	var my_id := str(OnlineService.account.get("account_id", "-"))
	for e in entries:
		if e is Dictionary:
			_list_box.add_child(entry_row(e, str(e.get("player_id", "")) == my_id))


## One player's line: place, name, wins and coins won online.
static func entry_row(e: Dictionary, mine: bool) -> Control:
	var panel := PanelContainer.new()
	panel.name = "Entry%d" % int(e.get("rank", 0))
	var bg := Color(Palette.ACCENT, 0.16) if mine else Color(1, 1, 1, 0.04)
	panel.add_theme_stylebox_override("panel", UIKit.flat_style(bg, 14, Color(Palette.ACCENT, 0.7) if mine else Color(0, 0, 0, 0), 2 if mine else 0, 10))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)
	var place := int(e.get("rank", 0))
	var rank := UIKit.title(str(place), 22, MEDAL_COLORS[place - 1] if place >= 1 and place <= 3 else Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	rank.custom_minimum_size = Vector2(44, 0)
	row.add_child(rank)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var name_label := UIKit.title(str(e.get("display_name", "Player")) + ("  (you)" if mine else ""), 18, Palette.ACCENT if mine else Palette.TEXT)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	texts.add_child(name_label)
	var wins := int(e.get("wins", 0))
	var detail := "%d win%s, %d played" % [wins, "" if wins == 1 else "s", int(e.get("games_played", 0))]
	if int(e.get("tournament_wins", 0)) > 0:
		detail += ", %d cup%s" % [int(e.tournament_wins), "" if int(e.tournament_wins) == 1 else "s"]
	texts.add_child(UIKit.label(detail, 13, Palette.TEXT_MUTED))
	row.add_child(texts)
	row.add_child(_coins_label(int(e.get("coins_won", 0)), 18))
	return panel


static func _coins_label(amount: int, font_size: int) -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(UIKit.coin_icon(font_size + 6))
	box.add_child(UIKit.title(str(amount), font_size, Palette.GOLD_TOP))
	return box


func _clear(box: Node) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func handle_back() -> void:
	SceneRouter.goto("home")
