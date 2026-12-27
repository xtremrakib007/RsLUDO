extends BaseScreen
## Online hub for Classic Ludo. Step by step: a sign-in popup (Google, email or guest),
## then SELECT PLAYERS and SELECT GAME (with live player counts from the server) and
## NEXT to find a match. Below: private rooms by code, players online and tournaments.

const AccountScreenScript := preload("res://scripts/ui/screens/account_screen.gd")
const STATUS_TEXT := {"online": "Online", "in_room": "In a room", "playing": "Playing", "in_tournament": "In a tournament"}
## SELECT PLAYERS choices: random players online, or you and a friend against two random players.
const PLAYER_CHOICES := [
	{"id": "2", "title": "2 PLAYERS\nONLINE"},
	{"id": "3", "title": "3 PLAYERS\nONLINE"},
	{"id": "4", "title": "4 PLAYERS\nONLINE"},
	{"id": "friends", "title": "2 FRIENDS\n2 ONLINE"},
]
## SELECT GAME choices: the modes the online server plays.
const GAME_CHOICES := [
	{"id": "classic", "title": "CLASSIC", "color": Color("3f6fe0")},
	{"id": "team_up", "title": "TEAM UP 2 VS 2", "color": Color("2fa65a")},
	{"id": "quick", "title": "QUICK", "color": Color("e0731f")},
]
## The room card line for a Quick mode room.
const QUICK_ROOM_TEXT := "Quick: 2 pawns each, first to bring both home wins"
const PLAYERS_HELP := "2, 3 or 4 PLAYERS ONLINE: play against random players.\n2 FRIENDS, 2 ONLINE: get a team code for a friend, then you two play Team Up against two random players."
const GAME_HELP := "CLASSIC: everyone for themselves, first home wins.\nTEAM UP 2 VS 2: partners sit opposite and win together. It needs 4 players.\nQUICK: 2 pawns each, both start on the board, and the first player to bring both home wins."

var _url: LineEdit
var _name: LineEdit
var _code: LineEdit
var _status: Label
var _connect_button: Button
var _account_label: Label
var _account_button: Button
var _online_label: Label
var _invite_card: Control
var _invite_label: Label
## SELECT PLAYERS, SELECT GAME and NEXT; hidden while you are in a room.
var _picker: VBoxContainer
var _player_tiles: Dictionary = {}
var _game_buttons: Dictionary = {}
var _game_counts: Dictionary = {}
var _next_button: Button
var _friends_card: Control
var _room_card: Control
var _room_info: Label
var _ready_button: Button
var _start_button: Button
var _copy_code_button: Button
var _share_button: Button
var _leave_button: Button
## The sign-in popup shown before online play.
var _login_layer: Control
var _login_note: Label
var _login_google: Button
var _login_pending: Control
## Where this player's Team Up party stands (see party_state).
var _party := ""
var _players_box: VBoxContainer
var _friends_button: Button
var _active_room_code := ""
var _room_status := ""
var _room_has_space := false
var _is_host := false
var _my_ready := false
## What the play-mode picker or Home asked for (see AppState.pending_online_action),
## run once the game is connected and the sign-in popup is closed.
var _queued_action: Dictionary = {}


func build() -> void:
	add_header("Online Ludo")
	content.add_child(_account_card())
	content.add_child(_invite_banner())
	content.add_child(_room_section())
	content.add_child(_picker_section())
	content.add_child(_friends_section())
	content.add_child(_players_section())
	_friends_button = UIKit.button("FRIENDS", UIKit.ButtonKind.SECONDARY, 60)
	_friends_button.pressed.connect(SceneRouter.goto.bind("friends"))
	content.add_child(_friends_button)
	var tournaments := UIKit.button("TOURNAMENTS", UIKit.ButtonKind.SECONDARY, 60)
	tournaments.pressed.connect(SceneRouter.goto.bind("tournaments"))
	content.add_child(tournaments)
	content.add_child(_server_card())

	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.message_received.connect(_on_message)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh_account())
	OnlineService.presence_changed.connect(_on_presence)
	OnlineService.friends_changed.connect(_on_friends_changed)
	OnlineService.social_sign_in_changed.connect(_on_social_changed)
	InviteLinks.code_received.connect(_on_invite_code)
	_refresh_account()
	_refresh_connection_ui()
	_apply_mode_counts(OnlineService.mode_counts)
	if OnlineService.is_connected_to_server():
		_status.text = "Connected. Pick players and a game, then tap NEXT."
		OnlineService.request_online_players()
		if not OnlineService.room_snapshot.is_empty():
			_show_room(OnlineService.room_snapshot)
	elif not OnlineService.server_url().is_empty() and OnlineService.ensure_connected(_name.text):
		_status.text = "Connecting..."
	_show_invite()
	_on_friends_changed()
	# New visitors who are not signed in see the sign-in popup first, unless they came
	# from a friend's invite link: then they join as a guest straight away.
	_build_login_popup()
	var from_invite := not InviteLinks.pending_code.is_empty()
	if OnlineService.wants_sign_in_first() and not from_invite:
		show_login()
	if from_invite:
		_join_from_invite_link()
	_take_queued_action(from_invite)


## Which games can be played with a SELECT PLAYERS choice: Team Up needs four
## players, and teaming up with a friend is always Team Up.
static func games_for_players(players_id: String) -> Array:
	match players_id:
		"4":
			return ["classic", "team_up", "quick"]
		"friends":
			return ["team_up"]
	return ["classic", "quick"]


## Why a game can't be picked with these players ("" when it can).
static func game_unavailable_text(players_id: String, game_id: String) -> String:
	if game_id in games_for_players(players_id):
		return ""
	return "With a friend you play Team Up." if players_id == "friends" else "Team Up needs 4 players."


## What NEXT does: {"kind": "quick", "count": n, "team": bool} for a random match
## (with "quick_game": true for Quick mode), or {"kind": "party"} to get a team code for a friend.
static func next_action(players_id: String, game_id: String) -> Dictionary:
	if players_id == "friends":
		return {"kind": "party"}
	var count := int(players_id)
	var action := {"kind": "quick", "count": count, "team": game_id == "team_up" and count == 4}
	if game_id == "quick":
		action["quick_game"] = true
	return action


## The size and kind of a private room for these choices (a friend's team plays Team Up with four).
static func room_choice(players_id: String, game_id: String) -> Dictionary:
	var count := 4 if players_id == "friends" else int(players_id)
	var choice := {"count": count, "team": count == 4 and (game_id == "team_up" or players_id == "friends")}
	if game_id == "quick" and players_id != "friends":
		choice["quick_game"] = true
	return choice


## The line under a game button, from the server's live counts. "" when the server sent none.
static func players_count_text(modes: Dictionary, game_id: String) -> String:
	if not modes.has(game_id):
		return ""
	var n := int(modes[game_id])
	if n <= 0:
		return "No one playing yet. Be the first!"
	return "Players: %s" % group_digits(n)


## 1280 -> "1,280".
static func group_digits(n: int) -> String:
	var digits := str(absi(n))
	var out := ""
	while digits.length() > 3:
		out = "," + digits.substr(digits.length() - 3) + out
		digits = digits.substr(0, digits.length() - 3)
	return ("-" if n < 0 else "") + digits + out


## Status line while a random match fills up, e.g. "Searching for players: 2 of 4 found...".
static func searching_text(room: Dictionary) -> String:
	var seats: Array = room.get("players", [])
	var found := seats.filter(func(p: Variant) -> bool: return p != null).size()
	return "Searching for players: %d of %d found. The match starts when everyone is here." % [found, int(room.get("player_count", seats.size()))] + bot_fill_note(room)


## " If nobody else joins within 20 seconds, bots take the empty seats." when the server fills
## quick matches with bots (rooms say how long it waits in bot_fill_ms), else "".
static func bot_fill_note(room: Dictionary) -> String:
	var wait_ms := int(room.get("bot_fill_ms", 0)) if room.get("bot_fill_ms") != null else 0
	if wait_ms <= 0:
		return ""
	return " If nobody else joins within %d seconds, bots take the empty seats." % int(round(wait_ms / 1000.0))


## Where a Team Up party stands for this player: "" (not in a party), "waiting" (the
## partner has not joined yet), "ready" (both here, they can search) or "searching".
static func party_state(room: Dictionary, my_id: String) -> String:
	if str(room.get("status", "")) != "LOBBY":
		return ""
	var me := member_of(room, my_id)
	if me.is_empty() or not bool(me.get("party", false)):
		return ""
	if bool(room.get("quick", false)):
		return "searching"
	if not bool(room.get("party_lobby", false)):
		return ""
	var partner := partner_of(room, my_id)
	return "ready" if not partner.is_empty() and bool(partner.get("connected", true)) else "waiting"


static func member_of(room: Dictionary, player_id: String) -> Dictionary:
	for p in room.get("players", []):
		if p is Dictionary and str(p.get("player_id", "")) == player_id:
			return p
	return {}


## The friend you teamed up with: the other party player on your team (partners sit opposite).
static func partner_of(room: Dictionary, my_id: String) -> Dictionary:
	var me := member_of(room, my_id)
	if me.is_empty():
		return {}
	for p in room.get("players", []):
		if p is Dictionary and str(p.get("player_id", "")) != my_id and bool(p.get("party", false)) and int(p.get("seat", -1)) % 2 == int(me.get("seat", 0)) % 2:
			return p
	return {}


## Team colours for a seat: partners sit opposite, so Red+Yellow or Green+Blue.
static func team_colours(seat: int) -> String:
	return "Red and Yellow" if seat % 2 == 0 else "Green and Blue"


## The room card text for a Team Up party, or "" when the room is not one.
static func party_text(room: Dictionary, my_id: String) -> String:
	var state := party_state(room, my_id)
	if state.is_empty():
		return ""
	var partner_name := str(partner_of(room, my_id).get("display_name", "your partner"))
	var colours := team_colours(int(member_of(room, my_id).get("seat", 0)))
	match state:
		"waiting":
			return "Your team code: %s\nTap SHARE INVITE to send your friend a link that opens your team, or they type the code under JOIN A FRIEND. Then you search for opponents together." % str(room.get("code", ""))
		"ready":
			return "%s is your partner. You play %s.\nTap FIND OPPONENTS to play 2 vs 2 against random players." % [partner_name, colours]
	var found := (room.get("players", []) as Array).filter(func(p: Variant) -> bool: return p != null).size()
	return "You and %s are searching for opponents: %d of 4 players found. You play %s." % [partner_name, found, colours] + bot_fill_note(room)


## Players type the server address only when this build has none built in,
## or they already chose a different one.
static func shows_server_field(current: String, built_in: String) -> bool:
	return built_in.is_empty() or current != built_in


func _field_card(caption: String, field: Control) -> Control:
	var card := UIKit.card(Palette.PANEL, 18, 12)
	var box := VBoxContainer.new()
	box.add_child(UIKit.label(caption, 13, Palette.TEXT_MUTED))
	box.add_child(field)
	card.add_child(box)
	return card


func _line_edit(placeholder: String, text: String = "") -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.text = text
	edit.custom_minimum_size.y = 56
	edit.select_all_on_focus = true
	return edit


func _account_card() -> Control:
	var card := UIKit.card(Color("10214c"), 20, 14)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_account_label = UIKit.label("", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	texts.add_child(_account_label)
	_online_label = UIKit.label("Offline", 14, Palette.TEXT_MUTED)
	texts.add_child(_online_label)
	row.add_child(texts)
	_account_button = UIKit.button("SIGN IN", UIKit.ButtonKind.SECONDARY, 54)
	_account_button.custom_minimum_size.x = 150
	_account_button.pressed.connect(SceneRouter.goto.bind("account"))
	row.add_child(_account_button)
	card.add_child(row)
	return card


func _server_card() -> Control:
	var card := UIKit.card(Palette.PANEL, 18, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_url = _line_edit("Online server URL (wss://...)", OnlineService.server_url())
	# Builds that ship with the server address don't ask players for it.
	if shows_server_field(OnlineService.server_url(), OnlineService.built_in_server_url()):
		box.add_child(UIKit.label("SERVER ADDRESS", 13, Palette.TEXT_MUTED))
	else:
		_url.visible = false
	box.add_child(_url)
	box.add_child(UIKit.label("PLAYER NAME", 13, Palette.TEXT_MUTED))
	_name = _line_edit("Your player name", AppState.guest_name if AppState.has_profile() else "Guest Player")
	_name.max_length = 18
	box.add_child(_name)
	_connect_button = UIKit.button("CONNECT", UIKit.ButtonKind.SECONDARY, 56)
	_connect_button.pressed.connect(_toggle_connection)
	box.add_child(_connect_button)
	card.add_child(box)
	return card


func _invite_banner() -> Control:
	var card := UIKit.card(Color("3b2a6b"), 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_invite_label = UIKit.label("", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_invite_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var accept := UIKit.button("JOIN", UIKit.ButtonKind.PRIMARY, 54)
	accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	accept.pressed.connect(func() -> void:
		OnlineService.accept_invite()
		_invite_card.visible = false)
	row.add_child(accept)
	var decline := UIKit.button("NO THANKS", UIKit.ButtonKind.SECONDARY, 54)
	decline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	decline.pressed.connect(func() -> void:
		OnlineService.decline_invite()
		_invite_card.visible = false)
	row.add_child(decline)
	box.add_child(row)
	card.add_child(box)
	_invite_card = card
	card.visible = false
	return card


## SELECT PLAYERS and SELECT GAME cards, then NEXT and the status line.
func _picker_section() -> Control:
	_picker = VBoxContainer.new()
	_picker.add_theme_constant_override("separation", 16)
	var players_card := _picker_card("SELECT PLAYERS", PLAYERS_HELP)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	for choice in PLAYER_CHOICES:
		var tile := _player_tile(choice)
		grid.add_child(tile)
		_player_tiles[choice.id] = tile
	players_card.get_child(0).add_child(grid)
	_picker.add_child(players_card)

	var game_card := _picker_card("SELECT GAME", GAME_HELP)
	for choice in GAME_CHOICES:
		game_card.get_child(0).add_child(_game_row(choice))
	_picker.add_child(game_card)

	_next_button = UIKit.button("NEXT", UIKit.ButtonKind.PRIMARY, 72)
	_next_button.add_theme_font_size_override("font_size", 30)
	_next_button.pressed.connect(_on_next_pressed)
	_picker.add_child(_next_button)
	var hint := "Not connected. Tap CONNECT below to go online." if not OnlineService.server_url().is_empty() else "Not connected. Enter your deployed server address below."
	_status = UIKit.label(hint, 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 10)
	holder.add_child(_picker)
	holder.add_child(_status)
	_select_players(OnlineService.picked_players)
	return holder


## A glass card with a gold title and a "?" help button.
func _picker_card(title_text: String, help: String) -> PanelContainer:
	var card := UIKit.card(Color("12286a"), 26, 18)
	var style: GlossStyle = card.get_theme_stylebox("panel")
	style.border_color = Color(Palette.GOLD_TOP, 0.75)
	style.border_width = 2.5
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var head := HBoxContainer.new()
	var balance := Control.new()
	balance.custom_minimum_size = Vector2(48, 48)
	head.add_child(balance)
	var title := UIKit.title(title_text, 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override("font_outline_color", Color("5a3200"))
	title.add_theme_constant_override("outline_size", 6)
	head.add_child(title)
	var help_button := Button.new()
	help_button.text = "?"
	help_button.custom_minimum_size = Vector2(48, 48)
	help_button.focus_mode = Control.FOCUS_NONE
	UIKit.style_raised_button(help_button, UIKit.gold_style(24, false, 4), UIKit.gold_style(24, true, 4))
	help_button.add_theme_color_override("font_color", Palette.TEXT_DARK)
	help_button.add_theme_font_override("font", UIKit.title_font())
	help_button.add_theme_font_size_override("font_size", 26)
	help_button.pressed.connect(show_toast.bind(help))
	head.add_child(help_button)
	box.add_child(head)
	card.add_child(box)
	return card


func _player_tile(choice: Dictionary) -> Button:
	var tile := Button.new()
	tile.toggle_mode = true
	tile.focus_mode = Control.FOCUS_NONE
	tile.custom_minimum_size = Vector2(0, 200)
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tile.set_meta("choice", choice.id)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_top = 12
	box.offset_bottom = -12
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 6)
	box.add_child(UIKit.title(str(choice.title), 22, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	var art := HBoxContainer.new()
	art.alignment = BoxContainer.ALIGNMENT_CENTER
	art.add_theme_constant_override("separation", 2)
	match str(choice.id):
		"2":
			art.add_child(_pawn(0))
			art.add_child(UIKit.title("VS", 20, Palette.GOLD_TOP))
			art.add_child(_pawn(1))
		"3":
			for seat in [0, 1, 2]:
				art.add_child(_pawn(seat))
		"4":
			for seat in [0, 1, 2, 3]:
				art.add_child(_pawn(seat))
		"friends":
			art.add_child(_pawn(0))
			art.add_child(_pawn(2))
			art.add_child(UIKit.title("+", 24, Palette.GOLD_TOP))
			art.add_child(GameIcon.new(GameIcon.Kind.GLOBE, 44))
	box.add_child(art)
	var ring_row := CenterContainer.new()
	var ring := CheckRing.new()
	ring.name = "Ring"
	ring_row.add_child(ring)
	box.add_child(ring_row)
	UIKit.ignore_mouse_recursive(box)
	tile.add_child(box)
	tile.pressed.connect(_select_players.bind(str(choice.id)))
	UIKit.add_press_feedback(tile)
	return tile


func _pawn(seat: int) -> Control:
	var pawn := PawnPreview.new(seat)
	pawn.custom_minimum_size = Vector2(40, 48)
	return pawn


## One SELECT GAME row: a coloured pill with a check ring, and the live player count under it.
func _game_row(choice: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var pill := Button.new()
	pill.toggle_mode = true
	pill.focus_mode = Control.FOCUS_NONE
	pill.custom_minimum_size = Vector2(0, 76)
	pill.text = str(choice.title)
	pill.alignment = HORIZONTAL_ALIGNMENT_CENTER
	pill.add_theme_font_override("font", UIKit.title_font())
	pill.add_theme_font_size_override("font_size", 30)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		pill.add_theme_color_override(state, Palette.TEXT)
	pill.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.45))
	pill.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.35))
	pill.add_theme_constant_override("outline_size", 4)
	var color: Color = choice.color
	UIKit.style_raised_button(pill, UIKit.raised_style(color, 38), UIKit.raised_style(color, 38, true))
	var ring := CheckRing.new()
	ring.name = "Ring"
	ring.position = Vector2(12, 12)
	pill.add_child(ring)
	pill.pressed.connect(_select_game.bind(str(choice.id)))
	UIKit.add_press_feedback(pill)
	box.add_child(pill)
	var count_row := HBoxContainer.new()
	count_row.alignment = BoxContainer.ALIGNMENT_CENTER
	count_row.add_theme_constant_override("separation", 8)
	var dot := UIKit.color_dot(Color("38d39f"), 14)
	dot.name = "Dot"
	count_row.add_child(dot)
	var count := UIKit.label("", 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	count_row.add_child(count)
	box.add_child(count_row)
	_game_buttons[choice.id] = pill
	_game_counts[choice.id] = count
	return box


## PLAY WITH FRIENDS: a private room with your picks, or join one by its code.
func _friends_section() -> Control:
	var card := UIKit.card(Palette.PANEL, 18, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(UIKit.label("PLAY WITH FRIENDS", 13, Palette.TEXT_MUTED))
	var create := UIKit.button("CREATE ROOM", UIKit.ButtonKind.SECONDARY, 58)
	create.pressed.connect(func() -> void:
		var room := room_choice(OnlineService.picked_players, OnlineService.picked_game)
		OnlineService.create_room(int(room.count), bool(room.team), bool(room.get("quick_game", false))))
	box.add_child(create)
	box.add_child(UIKit.label("A private room with the players and game you picked above. Friends join with its code.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	box.add_child(UIKit.label("JOIN A FRIEND", 13, Palette.TEXT_MUTED))
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 10)
	_code = _line_edit("Room or team code")
	_code.max_length = 8
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code.text_submitted.connect(func(_text: String) -> void: _join_by_code())
	join_row.add_child(_code)
	var join := UIKit.button("JOIN", UIKit.ButtonKind.SECONDARY, 56)
	join.custom_minimum_size.x = 120
	join.pressed.connect(_join_by_code)
	join_row.add_child(join)
	box.add_child(join_row)
	card.add_child(box)
	_friends_card = card
	return card


func _room_section() -> Control:
	var card := UIKit.card(Color("163563"), 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(UIKit.label("YOUR ROOM", 13, Palette.TEXT_MUTED))
	_room_info = UIKit.label("No room joined.", 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	box.add_child(_room_info)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	_ready_button = UIKit.button("I'M READY", UIKit.ButtonKind.SECONDARY, 56)
	_ready_button.pressed.connect(func() -> void: OnlineService.set_ready(not _my_ready))
	_start_button = UIKit.button("START MATCH", UIKit.ButtonKind.PRIMARY, 56)
	_start_button.pressed.connect(_on_start_pressed)
	_share_button = UIKit.button("SHARE INVITE", UIKit.ButtonKind.PRIMARY, 56)
	_share_button.name = "ShareInviteButton"
	_share_button.pressed.connect(_share_invite)
	_copy_code_button = UIKit.button("COPY CODE", UIKit.ButtonKind.SECONDARY, 56)
	_copy_code_button.pressed.connect(_copy_room_code)
	_leave_button = UIKit.button("LEAVE ROOM", UIKit.ButtonKind.GHOST, 56)
	_leave_button.pressed.connect(OnlineService.leave_room)
	for button in [_ready_button, _start_button, _share_button, _copy_code_button, _leave_button]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(button)
	box.add_child(grid)
	card.add_child(box)
	_room_card = card
	card.visible = false
	return card


func _players_section() -> Control:
	var card := UIKit.card(Palette.PANEL, 18, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var head := HBoxContainer.new()
	var title := UIKit.label("PLAYERS ONLINE", 13, Palette.TEXT_MUTED)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var refresh := UIKit.button("REFRESH", UIKit.ButtonKind.GHOST, 40)
	refresh.custom_minimum_size.x = 110
	refresh.pressed.connect(OnlineService.request_online_players)
	head.add_child(refresh)
	box.add_child(head)
	_players_box = VBoxContainer.new()
	_players_box.add_theme_constant_override("separation", 6)
	box.add_child(_players_box)
	card.add_child(box)
	_render_players([])
	return card


func _select_players(players_id: String) -> void:
	if not _player_tiles.has(players_id):
		players_id = "4"
	OnlineService.picked_players = players_id
	for id in _player_tiles:
		var tile: Button = _player_tiles[id]
		var on: bool = id == players_id
		tile.set_pressed_no_signal(on)
		_style_tile(tile, on)
		(tile.find_child("Ring", true, false) as CheckRing).checked = on
	# Keep the game when it still fits, otherwise take the first one that does.
	var games := games_for_players(players_id)
	_select_game(OnlineService.picked_game if OnlineService.picked_game in games else str(games[0]))


func _select_game(game_id: String) -> void:
	var games := games_for_players(OnlineService.picked_players)
	if not game_id in games:
		game_id = str(games[0])
	OnlineService.picked_game = game_id
	for id in _game_buttons:
		var pill: Button = _game_buttons[id]
		var on: bool = id == game_id
		pill.disabled = not id in games
		pill.set_pressed_no_signal(on)
		(pill.find_child("Ring", true, false) as CheckRing).checked = on
	_apply_mode_counts(OnlineService.mode_counts)


func _style_tile(tile: Button, selected: bool) -> void:
	var normal := UIKit.raised_style(Color("1f3f8f") if selected else Color("1a2f66"), 26, false, 10)
	if selected:
		normal.border_color = Palette.GOLD_TOP
		normal.border_width = 3.0
		normal.shadow_color = Color(Palette.GOLD_BOTTOM, 0.35)
	UIKit.style_raised_button(tile, normal, normal)


## Shows the server's live counts under each game, or why a game can't be picked now.
func _apply_mode_counts(modes: Dictionary) -> void:
	for id in _game_counts:
		var label: Label = _game_counts[id]
		var dot: Control = label.get_parent().get_node("Dot")
		var unavailable := game_unavailable_text(OnlineService.picked_players, id)
		var text := unavailable if not unavailable.is_empty() else players_count_text(modes, id)
		label.text = text
		label.add_theme_color_override("font_color", Palette.TEXT_MUTED if not unavailable.is_empty() else Palette.TEXT)
		dot.visible = unavailable.is_empty() and not text.is_empty()
		dot.modulate = Color.WHITE if int(modes.get(id, 0)) > 0 else Color(0.6, 0.6, 0.6)
		label.get_parent().visible = not text.is_empty()


## NEXT: find random players, or get a team code for your friend.
func _on_next_pressed() -> void:
	if not OnlineService.is_connected_to_server():
		_status.text = "Not connected yet. Tap CONNECT below, then NEXT."
		return
	var action := next_action(OnlineService.picked_players, OnlineService.picked_game)
	if action.kind == "party":
		OnlineService.create_party()
		_status.text = "Getting your team code..."
	else:
		OnlineService.quick_match(int(action.count), bool(action.team), bool(action.get("quick_game", false)))
		_status.text = "Looking for players..."


## The room card's main button: start a friends' match, or for a Team Up party find or stop finding opponents.
func _on_start_pressed() -> void:
	match _party:
		"ready":
			OnlineService.party_search()
		"searching":
			OnlineService.party_cancel()
		_:
			OnlineService.start_match()


func _join_by_code() -> void:
	var code := _code.text.strip_edges().to_upper()
	if code.length() != 8:
		_status.text = "Room codes are 8 letters or numbers."
		return
	OnlineService.join_room(code)


func _toggle_connection() -> void:
	if OnlineService.is_connected_to_server() or OnlineService.is_connecting():
		OnlineService.disconnect_server()
		_refresh_connection_ui()
		return
	if _url.text.strip_edges().is_empty():
		_status.text = "Server address is required. Deploy the RsLUDO server and enter its WSS URL."
		return
	var err := OnlineService.connect_server(_url.text, _name.text)
	if err == ERR_INVALID_PARAMETER:
		_status.text = "The address must start with wss:// (or ws:// for a local test server)."
	elif err != OK:
		_status.text = "Could not start connection (error %d)." % err
	else:
		_status.text = "Connecting..."
	_refresh_connection_ui()


func _refresh_connection_ui() -> void:
	var live := OnlineService.is_connected_to_server()
	_connect_button.text = "DISCONNECT" if live or OnlineService.is_connecting() else "CONNECT"
	_url.editable = not live
	_picker.modulate.a = 1.0 if live else 0.55
	_friends_card.modulate.a = 1.0 if live else 0.55
	if not live:
		_online_label.text = "Offline"
		_render_players([])


func _refresh_account() -> void:
	if OnlineService.is_signed_in():
		var stats: Dictionary = OnlineService.account.get("stats", {})
		_account_label.text = "Signed in as %s" % str(OnlineService.account.get("display_name", ""))
		_online_label.text = "Wins %d • Games %d • Cups %d" % [int(stats.get("wins", 0)), int(stats.get("games_played", 0)), int(stats.get("tournament_wins", 0))]
		_account_button.text = "ACCOUNT"
		hide_login()
		_name.text = str(OnlineService.account.get("display_name", _name.text))
		_name.editable = false
	else:
		_account_label.text = "Playing as a guest"
		_account_button.text = "SIGN IN"
		_name.editable = true


func _on_connection_changed(connected: bool, detail: String) -> void:
	_status.text = detail
	_refresh_connection_ui()
	if connected:
		OnlineService.request_online_players()
		_status.text = "Connected. Pick players and a game, then tap NEXT."
		_join_from_invite_link()
		_run_queued_action()
	else:
		_set_room_visible(false)


func _on_presence(count: int, players: Array) -> void:
	_apply_mode_counts(OnlineService.mode_counts)
	if not OnlineService.is_signed_in():
		_online_label.text = "%d player%s online" % [count, "" if count == 1 else "s"]
	_render_players(players)


## The FRIENDS button shows waiting requests, and blocked players leave the list.
func _on_friends_changed() -> void:
	var waiting := OnlineService.friend_requests_waiting()
	_friends_button.text = "FRIENDS (%d)" % waiting if waiting > 0 else "FRIENDS"
	_render_players(OnlineService.online_players)


## The invite card on this screen shows invites.
func _invite_style() -> String:
	return "none"


func _render_players(players: Array) -> void:
	for child in _players_box.get_children():
		child.queue_free()
	var others := players.filter(func(p: Variant) -> bool: return p is Dictionary and str(p.get("player_id", "")) != OnlineService.player_id and not OnlineService.is_blocked(p))
	if others.is_empty():
		var empty_text := "No other players online right now." if OnlineService.is_connected_to_server() else "Connect to see who is online."
		_players_box.add_child(UIKit.label(empty_text, 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		return
	var can_invite := _room_status == "LOBBY" and _room_has_space
	for p in others:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var status := str(p.get("status", "online"))
		row.add_child(UIKit.color_dot(Color("38d39f") if status == "online" else Color("f2b84b"), 14))
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_label := UIKit.title(str(p.get("display_name", "Player")) + ("  ✓" if bool(p.get("signed_in", false)) else ""), 17)
		name_label.clip_text = true
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		texts.add_child(name_label)
		texts.add_child(UIKit.label(STATUS_TEXT.get(status, "Online"), 13, Palette.TEXT_MUTED))
		row.add_child(texts)
		var invite := UIKit.button("INVITE", UIKit.ButtonKind.SECONDARY, 44)
		invite.custom_minimum_size.x = 104
		invite.disabled = not can_invite or status != "online"
		invite.tooltip_text = "Create a room first, then invite players." if not can_invite else ""
		invite.pressed.connect(OnlineService.invite_player.bind(str(p.get("player_id", ""))))
		row.add_child(invite)
		var more := UIKit.button("MORE", UIKit.ButtonKind.GHOST, 44)
		more.custom_minimum_size.x = 80
		more.pressed.connect(func() -> void: PlayerSheet.open(self, p))
		row.add_child(more)
		_players_box.add_child(row)


func _show_invite() -> void:
	var invite := OnlineService.pending_invite
	_invite_card.visible = not invite.is_empty()
	if not invite.is_empty():
		_invite_label.text = InvitePopup.text_for(invite)


func _on_message(message: Dictionary) -> void:
	var kind := str(message.get("type", ""))
	match kind:
		"ERROR":
			_status.text = OnlineService.error_text(message)
		"WELCOME":
			_status.text = "Connected. Pick players and a game, then tap NEXT."
		"AUTH_OK", "SOCIAL_LINKED":
			if OnlineService.is_signed_in():
				show_toast("Signed in as %s." % str(OnlineService.account.get("display_name", "")))
		"INVITE":
			_show_invite()
		"INVITE_SENT":
			show_toast("Invite sent to %s." % str(message.get("display_name", "player")))
		"INVITE_DECLINED":
			show_toast("%s can't play right now." % str(message.get("display_name", "The player")))
		"ROOM_CREATED", "ROOM_SNAPSHOT", "MATCHMAKING_STATUS", "RESYNC", "PARTY_UPDATE":
			var room: Dictionary = message.get("room", {})
			if not room.is_empty() and room.get("tournament_id") == null:
				_show_room(room)
			if kind == "PARTY_UPDATE":
				_status.text = "Your partner left. Share your team code to team up again." if str(message.get("reason", "")) == "PARTNER_LEFT" else "Search stopped. Tap FIND OPPONENTS when you are both ready."
			elif not _party.is_empty():
				pass # _show_party already says where the team stands.
			elif bool(room.get("quick", false)) and str(room.get("status", "")) == "LOBBY":
				_status.text = searching_text(room)
			elif kind == "MATCHMAKING_STATUS" and str(message.get("status", "")) == "SEARCHING":
				_status.text = "Searching for players... The match starts when the room is full."
		"LEFT_ROOM", "ROOM_CLOSED":
			_party = ""
			_set_room_visible(false)
			_room_status = ""
			_active_room_code = ""
			_status.text = "You left the room." if kind == "LEFT_ROOM" else "The room expired."
			_render_players(OnlineService.online_players)
		"MATCH_COMPLETED":
			_status.text = "Match result saved on the server."


func _show_room(room: Dictionary) -> void:
	_room_status = str(room.get("status", ""))
	_party = party_state(room, OnlineService.player_id)
	if _room_status == "PLAYING":
		return
	_set_room_visible(true)
	_is_host = str(room.get("host_id", "")) == OnlineService.player_id
	_active_room_code = str(room.get("code", ""))
	var seats: Array = room.get("players", [])
	_room_has_space = seats.any(func(p: Variant) -> bool: return p == null)
	_party = party_state(room, OnlineService.player_id)
	if not _party.is_empty():
		_show_party(room)
		return
	_ready_button.visible = true
	_leave_button.text = "LEAVE ROOM"
	var lines := ["Room code: %s" % _active_room_code]
	if bool(room.get("team", false)):
		lines.append("Team Up 2 vs 2: Red and Yellow against Green and Blue")
	elif bool(room.get("quick_game", false)):
		lines.append(QUICK_ROOM_TEXT)
	_my_ready = false
	for player in seats:
		if player == null:
			lines.append("•  Waiting for player...")
			continue
		var me := str(player.get("player_id", "")) == OnlineService.player_id
		if me:
			_my_ready = bool(player.get("ready", false))
		var tags: Array[String] = []
		if str(player.get("player_id", "")) == str(room.get("host_id", "")):
			tags.append("host")
		if not bool(player.get("connected", true)):
			tags.append("offline")
		lines.append("•  %s%s — %s%s" % [str(player.get("display_name", "Guest")), " (you)" if me else "", "Ready" if player.get("ready", false) else "Not ready", ("  [" + ", ".join(tags) + "]") if not tags.is_empty() else ""])
	if _room_status == "COMPLETED":
		lines.append("Match finished. Tap Rematch on the result screen or leave the room.")
	_room_info.text = "\n".join(lines)
	var lobby := _room_status == "LOBBY"
	var all_ready := not seats.is_empty() and seats.all(func(p: Variant) -> bool: return p != null and bool(p.get("ready", false)))
	_ready_button.text = "NOT READY" if _my_ready else "I'M READY"
	_ready_button.disabled = not lobby
	_start_button.disabled = not _is_host or not all_ready or not lobby
	_start_button.text = "START MATCH" if _is_host else "HOST STARTS"
	_copy_code_button.disabled = _active_room_code.is_empty()
	_share_button.disabled = not can_share_invite(room, OnlineService.player_id)
	if lobby:
		_status.text = "Share the room code or invite a player below." if _room_has_space else ("Everyone is here. Start when all are ready." if _is_host else "Waiting for the host to start.")
	_render_players(OnlineService.online_players)


## Room card for Team Up with a friend: team code, partner and the search.
func _show_party(room: Dictionary) -> void:
	var partner := partner_of(room, OnlineService.player_id)
	_room_has_space = _party == "waiting"
	var lines := [party_text(room, OnlineService.player_id)]
	if _party == "ready" and not bool(partner.get("connected", true)):
		lines.append("%s is offline." % str(partner.get("display_name", "Your partner")))
	_room_info.text = "\n".join(lines)
	_ready_button.visible = false
	_start_button.text = "STOP SEARCH" if _party == "searching" else "FIND OPPONENTS"
	_start_button.disabled = _party == "waiting"
	_copy_code_button.disabled = _party != "waiting"
	_share_button.disabled = not can_share_invite(room, OnlineService.player_id)
	_leave_button.text = "LEAVE TEAM"
	match _party:
		"waiting":
			_status.text = "Waiting for your partner. Share the team code or invite a player below."
		"ready":
			_status.text = "Your partner is here. Find opponents when you are both ready."
		"searching":
			_status.text = searching_text(room)
	_render_players(OnlineService.online_players)


func _copy_room_code() -> void:
	if _active_room_code.is_empty():
		return
	DisplayServer.clipboard_set(_active_room_code)
	show_toast("Team code copied. Send it to your partner." if _party == "waiting" else "Room code copied. Send it to your friend.")


## An invite link is worth sharing while a friend can still join: a Team Up party
## waiting for its partner, or a friends' room in the lobby with a free seat.
static func can_share_invite(room: Dictionary, my_id: String) -> bool:
	if str(room.get("code", "")).is_empty() or str(room.get("status", "")) != "LOBBY" or room.get("tournament_id") != null:
		return false
	var state := party_state(room, my_id)
	if not state.is_empty():
		return state == "waiting"
	if bool(room.get("quick", false)):
		return false
	var seats: Array = room.get("players", [])
	return seats.any(func(p: Variant) -> bool: return p == null)


## The invite text for this room, with its link.
func invite_message() -> String:
	var link := InviteLink.link_for(_active_room_code, InviteLink.base_url())
	return InviteLink.message_for(_active_room_code, link, _party == "waiting")


## SHARE INVITE: the phone's share sheet (or WhatsApp), with a link that opens this room.
func _share_invite() -> void:
	if _active_room_code.is_empty():
		return
	match InviteLink.share(invite_message()):
		"sheet":
			show_toast("Invite ready to send. It is copied too.")
		"whatsapp":
			show_toast("Opening WhatsApp. The invite is copied too.")
		_:
			show_toast("Invite link copied. Paste it in WhatsApp or any chat.")


func _on_invite_code(_code_text: String) -> void:
	_join_from_invite_link()


## Joins the room from an invite link once connected to the server.
func _join_from_invite_link() -> void:
	var code := InviteLinks.pending_code
	if code.is_empty():
		return
	_code.text = code
	hide_login()
	if not OnlineService.is_connected_to_server():
		if OnlineService.ensure_connected(_name.text):
			_status.text = "Connecting to join your friend's room %s..." % code
		else:
			_status.text = "Connect to the online server, then tap JOIN to enter room %s." % code
		return
	InviteLinks.take_pending()
	if code == _active_room_code:
		return
	OnlineService.join_room(code)
	_status.text = "Joining your friend's room %s..." % code


## The room card replaces the picker while you wait in a room or search.
func _set_room_visible(on: bool) -> void:
	_room_card.visible = on
	_picker.visible = not on
	_friends_card.visible = not on


# --- Sign-in popup -------------------------------------------------------------

func _build_login_popup() -> void:
	_login_layer = Control.new()
	_login_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_login_layer.visible = false
	add_child(_login_layer)
	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_login_layer.add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_login_layer.add_child(centre)
	var panel := UIKit.card(Color("12286a"), 30, 26)
	var style: GlossStyle = panel.get_theme_stylebox("panel")
	style.border_color = Color(Palette.GOLD_TOP, 0.8)
	style.border_width = 3.0
	panel.custom_minimum_size = Vector2(minf(560.0, size.x - 40.0) if size.x > 100.0 else 560.0, 0)
	centre.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	var head := HBoxContainer.new()
	var balance := Control.new()
	balance.custom_minimum_size = Vector2(52, 52)
	head.add_child(balance)
	var title := UIKit.title("Sign in to play online", 32, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_color_override("font_outline_color", Color("5a3200"))
	title.add_theme_constant_override("outline_size", 6)
	head.add_child(title)
	var close := IconButton.new(IconButton.Icon.BACK)
	close.custom_minimum_size = Vector2(52, 52)
	close.tooltip_text = "Back"
	close.pressed.connect(func() -> void:
		hide_login()
		SceneRouter.goto("home"))
	head.add_child(close)
	box.add_child(head)

	# The four pawns gathered round the globe: online play with friends.
	var art := HBoxContainer.new()
	art.alignment = BoxContainer.ALIGNMENT_CENTER
	art.add_theme_constant_override("separation", 4)
	for seat in [0, 1]:
		var pawn := PawnPreview.new(seat)
		pawn.custom_minimum_size = Vector2(64, 76)
		art.add_child(pawn)
	art.add_child(GameIcon.new(GameIcon.Kind.GLOBE, 84))
	for seat in [2, 3]:
		var pawn := PawnPreview.new(seat)
		pawn.custom_minimum_size = Vector2(64, 76)
		art.add_child(pawn)
	box.add_child(art)
	box.add_child(UIKit.label("An account keeps your wins, match history and cups on every device, and lets you join tournaments.", 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))

	_login_google = UIKit.button("CONTINUE WITH GOOGLE", UIKit.ButtonKind.PRIMARY, 62)
	UIKit.style_button(_login_google, Color.WHITE, Color("1f1f1f"), 2, 22, Color("dadce0"))
	_login_google.pressed.connect(_start_google)
	box.add_child(_login_google)
	var email := UIKit.button("SIGN IN WITH EMAIL", UIKit.ButtonKind.SECONDARY, 58)
	email.pressed.connect(func() -> void:
		hide_login()
		SceneRouter.goto("account"))
	box.add_child(email)
	var guest := UIKit.button("PLAY AS GUEST", UIKit.ButtonKind.GHOST, 54)
	guest.name = "GuestButton"
	guest.pressed.connect(_play_as_guest)
	box.add_child(guest)
	_login_note = UIKit.label("", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_login_note)

	# While the browser sign-in is open.
	_login_pending = HBoxContainer.new()
	_login_pending.add_theme_constant_override("separation", 10)
	var reopen := UIKit.button("OPEN SIGN-IN PAGE", UIKit.ButtonKind.SECONDARY, 50)
	reopen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reopen.pressed.connect(OnlineService.open_sign_in_page)
	_login_pending.add_child(reopen)
	var cancel := UIKit.button("CANCEL", UIKit.ButtonKind.GHOST, 50)
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(OnlineService.cancel_social_sign_in)
	_login_pending.add_child(cancel)
	_login_pending.visible = false
	box.add_child(_login_pending)


func show_login() -> void:
	_login_layer.visible = true
	_refresh_login()


## Takes the action asked for on Home or the play-mode picker and shows the matching
## choices in the picker. Dropped when a friend's invite link or a room comes first.
func _take_queued_action(from_invite: bool) -> void:
	_queued_action = AppState.pending_online_action
	AppState.pending_online_action = {}
	if _queued_action.is_empty():
		return
	if from_invite or not OnlineService.room_snapshot.is_empty():
		_queued_action = {}
		return
	var picked := picker_choice(_queued_action)
	if not picked.is_empty():
		_select_players(str(picked.players))
		_select_game(str(picked.game))
	if str(_queued_action.get("kind", "")) == "join":
		_code.text = str(_queued_action.get("code", ""))
	if not OnlineService.server_url().is_empty():
		_status.text = queued_status_text(_queued_action, false)
	_run_queued_action()


## The SELECT PLAYERS and SELECT GAME choices that match an action, or {} for a code.
static func picker_choice(action: Dictionary) -> Dictionary:
	match str(action.get("kind", "")):
		"party":
			return {"players": "friends", "game": "team_up"}
		"quick", "room":
			var game := "quick" if bool(action.get("quick_game", false)) else ("team_up" if bool(action.get("team", false)) else "classic")
			return {"players": str(int(action.get("count", 4))), "game": game}
	return {}


## The status line while a queued action waits for the connection, or once it runs.
static func queued_status_text(action: Dictionary, running: bool) -> String:
	if not running:
		return "Connecting... your game starts as soon as you're online."
	match str(action.get("kind", "")):
		"party":
			return "Getting your team code..."
		"room":
			return "Making your room..."
		"join":
			return "Joining room %s..." % str(action.get("code", ""))
	return "Looking for players..."


## Runs the queued action once connected and the sign-in popup is closed.
func _run_queued_action() -> void:
	if _queued_action.is_empty() or not OnlineService.is_connected_to_server() or is_login_visible():
		return
	if not OnlineService.room_snapshot.is_empty():
		_queued_action = {}
		return
	var action := _queued_action
	_queued_action = {}
	match str(action.get("kind", "")):
		"party":
			OnlineService.create_party()
		"room":
			OnlineService.create_room(int(action.get("count", 4)), bool(action.get("team", false)), bool(action.get("quick_game", false)))
		"join":
			OnlineService.join_room(str(action.get("code", "")))
		"quick":
			OnlineService.quick_match(int(action.get("count", 4)), bool(action.get("team", false)), bool(action.get("quick_game", false)))
		_:
			return
	_status.text = queued_status_text(action, true)


func hide_login() -> void:
	if is_instance_valid(_login_layer):
		_login_layer.visible = false
	_run_queued_action.call_deferred()


func is_login_visible() -> bool:
	return is_instance_valid(_login_layer) and _login_layer.visible


func _refresh_login() -> void:
	var guest: Button = _login_layer.find_child("GuestButton", true, false)
	guest.text = "PLAY AS GUEST (%s)" % _name.text.strip_edges() if not _name.text.strip_edges().is_empty() else "PLAY AS GUEST"
	_login_google.text = "CONTINUE WITH " + AccountScreenScript.providers_phrase(OnlineService.social_providers).to_upper()
	_login_pending.visible = OnlineService.is_social_sign_in_pending()
	if OnlineService.is_social_sign_in_pending():
		_login_note.text = "Finish signing in in your browser, then come back. This updates by itself."
	elif OnlineService.is_connected_to_server() and not OnlineService.has_social_sign_in():
		_login_note.text = "Google sign-in is not set up on this server yet. Sign in with email or play as a guest."
	else:
		_login_note.text = ""
	_login_note.visible = not _login_note.text.is_empty()
	_login_google.disabled = OnlineService.is_connected_to_server() and not OnlineService.has_social_sign_in()


func _start_google() -> void:
	if not OnlineService.is_connected_to_server():
		OnlineService.ensure_connected(_name.text)
		_login_note.text = "Connecting... tap CONTINUE WITH GOOGLE again in a moment."
		_login_note.visible = true
		return
	if not OnlineService.has_social_sign_in():
		_refresh_login()
		return
	_login_note.text = "Opening sign-in..."
	_login_note.visible = true
	OnlineService.social_sign_in(false)


func _on_social_changed(status: String) -> void:
	if not is_login_visible():
		return
	_refresh_login()
	if status == "failed":
		_login_note.text = "Sign-in was not completed. Try again, or play as a guest."
		_login_note.visible = true


func _play_as_guest() -> void:
	OnlineService.guest_chosen = true
	if OnlineService.is_social_sign_in_pending():
		OnlineService.cancel_social_sign_in()
	hide_login()


## A round check mark that fills gold when its choice is picked.
class CheckRing extends Control:
	var checked := false:
		set(value):
			checked = value
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(52, 52)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 2.0
		draw_circle(c, r, Color("0b1640") if not checked else Color("1b2f78"))
		draw_arc(c, r, 0.0, TAU, 40, Palette.GOLD_TOP, 4.0, true)
		draw_arc(c, r - 4.0, 0.0, TAU, 40, Color(Palette.GOLD_LIP, 0.8), 2.0, true)
		if checked:
			var s := r * 0.55
			var points := PackedVector2Array([c + Vector2(-s, 0.0), c + Vector2(-s * 0.3, s * 0.7), c + Vector2(s, -s * 0.65)])
			draw_polyline(points, Color("5a3200"), 9.0, true)
			draw_polyline(points, Palette.GOLD_TOP, 6.0, true)


func handle_back() -> void:
	_queued_action = {}
	if is_login_visible():
		hide_login()
		SceneRouter.goto("home")
		return
	SceneRouter.goto("home")
