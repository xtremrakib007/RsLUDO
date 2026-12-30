extends HubScreen
## Online hub, laid out like Home. It shows one of three views:
## - the hub: pick Classic, Quick, 1 Kill Win or Snake Ludo, then one tap on a tile finds a match; below it
##   private rooms, joining by code, and which friends and recent players are online;
## - searching: the seats filling up, a countdown and CANCEL;
## - your room or team: the seats, the code to share and what you can do next.
## New visitors see a sign-in popup first (Google, email or guest).

const AccountScreenScript := preload("res://scripts/ui/screens/account_screen.gd")
const STATUS_TEXT := {"online": "Online", "in_room": "In a room", "playing": "Playing", "in_tournament": "In a tournament"}
## The games you can pick for the player-count tiles.
const GAMES := {"classic": "4 pawns each. First to bring them all home wins.", "quick": "2 pawns each. First to bring both home wins.", "kill": "The first player to capture a pawn wins. Stars are safe!", "snakes_ladders": "Climb the ladders, dodge the snakes, first to 100 wins."}
const GAME_TITLES := {"classic": "Classic", "quick": "Quick", "kill": "1 Kill Win", "snakes_ladders": "Snake Ludo"}
const SNAKES_ROOM_TEXT := "Snakes & Ladders on a surprise board, first to 100 wins"
const KILL_ROOM_TEXT := "The first player to capture a pawn wins"
## The room card line for a Quick mode room.
const QUICK_ROOM_TEXT := "Quick: 2 pawns each, first to bring both home wins"
const SHOWN_PLAYERS := 20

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
## The play tiles; hidden while you search or are in a room.
var _picker: VBoxContainer
## player count ("2" to "6"), "team_up" or "friends" -> its tile
var _player_tiles: Dictionary = {}
var _game_buttons: Dictionary = {}
var _game_counts: Dictionary = {}
var _game_note: Label
var _entry: EntryPicker
## "hub", "search" or "room"
var _view := "hub"
var _search_card: Control
var _search_title: Label
var _search_seats: GridContainer
var _search_note: Label
var _cancel_button: Button
## When bots take the empty seats (ticks ms); -1 when they never do.
var _bots_at_ms := -1
var _room_title: Label
var _room_seats: GridContainer
var _code_label: Label
var _players_card: Control
var _server_box: Control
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
	add_header("Play Online")
	content.add_child(_account_card())
	content.add_child(_invite_banner())
	content.add_child(_search_section())
	content.add_child(_room_section())
	content.add_child(_picker_section())
	_status = UIKit.label("", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	content.add_child(_friends_section())
	content.add_child(_players_section())
	_server_box = _server_card()
	content.add_child(_server_box)
	add_nav("")
	_set_view("hub")

	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.message_received.connect(_on_message)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh_account())
	OnlineService.presence_changed.connect(_on_presence)
	OnlineService.cloud_synced.connect(func(_changed: bool) -> void:
		_entry.refresh()
		_run_queued_action())
	OnlineService.friends_changed.connect(_on_friends_changed)
	OnlineService.social_sign_in_changed.connect(_on_social_changed)
	InviteLinks.code_received.connect(_on_invite_code)
	_refresh_account()
	_refresh_connection_ui()
	_apply_mode_counts(OnlineService.mode_counts)
	if OnlineService.is_connected_to_server():
		OnlineService.request_online_players()
		if not OnlineService.room_snapshot.is_empty():
			_show_room(OnlineService.room_snapshot)
	elif not OnlineService.server_url().is_empty() and OnlineService.ensure_connected(_name.text):
		_status.text = "Connecting..."
	elif OnlineService.server_url().is_empty():
		_status.text = "Enter your server's address below to play online."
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


## What a tile does: {"kind": "quick", "count": n, "team": bool} for a random match (with
## "quick_game", "kill_game" or "snakes_game": true for those games), or {"kind": "party"} to get a team code for a friend.
static func next_action(tile_id: String, game_id: String, entry: int = 0) -> Dictionary:
	match tile_id:
		"friends":
			return {"kind": "party"}
		"team_up":
			return {"kind": "quick", "count": 4, "team": true}
	var action := {"kind": "quick", "count": int(tile_id), "team": false}
	if game_id == "quick":
		action["quick_game"] = true
	elif game_id == "kill":
		action["kill_game"] = true
	elif game_id == "snakes_ladders":
		action["snakes_game"] = true
	if entry > 0:
		action["entry"] = entry
	return action


## "12 playing" from the server's live counts; "" when nobody is, or an older server sent none.
static func players_count_text(modes: Dictionary, game_id: String) -> String:
	var n := int(modes.get(game_id, 0))
	return "%s playing now" % group_digits(n) if n > 0 else ""


## 1280 -> "1,280".
static func group_digits(n: int) -> String:
	var digits := str(absi(n))
	var out := ""
	while digits.length() > 3:
		out = "," + digits.substr(digits.length() - 3) + out
		digits = digits.substr(0, digits.length() - 3)
	return ("-" if n < 0 else "") + digits + out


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
			return "Send your friend an invite, or let them type this code. Then you find opponents together."
		"ready":
			return "%s is your partner. You play %s.\nTap FIND OPPONENTS to play 2 vs 2 against random players." % [partner_name, colours]
	var found := (room.get("players", []) as Array).filter(func(p: Variant) -> bool: return p != null).size()
	return "You and %s are searching for opponents: %d of 4 players found. You play %s." % [partner_name, found, colours]


## Players type the server address only when this build has none built in,
## or they already chose a different one.
static func shows_server_field(current: String, built_in: String) -> bool:
	return built_in.is_empty() or current != built_in


func _line_edit(placeholder: String, text: String = "") -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.text = text
	edit.custom_minimum_size.y = 56
	edit.select_all_on_focus = true
	return edit


## Who you are and how many players are online, on one slim line like Home's top bar.
func _account_card() -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.5), 30, Color(Palette.GOLD_TOP, 0.3), 2, 12))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_child(TokenButton.small())
	_account_label = UIKit.title("", 19)
	_account_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_account_label.clip_text = true
	_account_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_account_label)
	_online_label = UIKit.label("", 16, Color("7ff0bd"))
	row.add_child(_online_label)
	_account_button = UIKit.button("SIGN IN", UIKit.ButtonKind.SECONDARY, 46)
	_account_button.custom_minimum_size.x = 120
	_account_button.pressed.connect(SceneRouter.goto.bind("account"))
	row.add_child(_account_button)
	panel.add_child(row)
	return panel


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
	# Players never need this: the game connects by itself. Kept for builds without an address.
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


## Classic, Quick, 1 Kill Win or Snake Ludo on top, then tiles like Home's: one tap finds a match.
func _picker_section() -> Control:
	_picker = VBoxContainer.new()
	_picker.name = "Picker"
	_picker.add_theme_constant_override("separation", 14)
	_picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var games := HBoxContainer.new()
	games.add_theme_constant_override("separation", 8)
	for id in GAMES:
		games.add_child(_game_button(id))
	_picker.add_child(games)
	_game_note = UIKit.label("", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	_picker.add_child(_game_note)
	_entry = EntryPicker.new()
	_entry.picked.connect(func(_amount: int) -> void: _refresh_tiles())
	_picker.add_child(_entry)
	var big := HBoxContainer.new()
	big.add_theme_constant_override("separation", 14)
	big.size_flags_vertical = Control.SIZE_EXPAND_FILL
	big.size_flags_stretch_ratio = 0.6
	big.add_child(_tile("2", "2 PLAYERS", " ", Color("f2a41f"), PlayTileArt.new("2", [0, 2], 1), 270, 26))
	big.add_child(_tile("4", "4 PLAYERS", " ", Color("5b4fd6"), PlayTileArt.new("4", [0, 1, 2, 3], 2), 270, 26))
	_picker.add_child(big)
	var small := HBoxContainer.new()
	small.add_theme_constant_override("separation", 10)
	small.size_flags_vertical = Control.SIZE_EXPAND_FILL
	small.size_flags_stretch_ratio = 0.3
	small.add_child(_tile("3", "3 PLAYERS", " ", Color("3a7fd0"), PlayTileArt.new("3", [0, 1, 2]), 180, 17))
	small.add_child(_tile("5", "5 PLAYERS", " ", Color("d9661f"), PlayTileArt.new("5", [0, 1, 2, 3, 4]), 180, 17))
	small.add_child(_tile("6", "6 PLAYERS", " ", Color("8a3fc4"), PlayTileArt.new("6", [0, 1, 2, 3, 4, 5]), 180, 17))
	_picker.add_child(small)
	var pairs := HBoxContainer.new()
	pairs.add_theme_constant_override("separation", 10)
	pairs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pairs.size_flags_stretch_ratio = 0.3
	pairs.add_child(_tile("team_up", "TEAM UP", "2 vs 2", Color("2f9e5a"), PlayTileArt.new("", [0, 1, 2, 3], 0, GameIcon.Kind.PEOPLE), 180, 17))
	pairs.add_child(_tile("friends", "TEAM UP", "with a friend", Color("c9416a"), PlayTileArt.new("", [0, 2], 0, GameIcon.Kind.HEART), 180, 17))
	_picker.add_child(pairs)
	_select_game(OnlineService.picked_game)
	return _picker


func _tile(id: String, title_text: String, subtitle: String, tint: Color, art: PlayTileArt, height: int, title_size: int) -> Button:
	var tile := LobbyKit.play_tile("Tile" + id.capitalize().replace(" ", ""), title_text, subtitle, tint, art, height, title_size)
	tile.pressed.connect(_play_tile.bind(id))
	_player_tiles[id] = tile
	return tile


## A tile was tapped: find that match now, or as soon as the game is connected.
func _play_tile(id: String) -> void:
	_queued_action = next_action(id, OnlineService.picked_game, OnlineService.picked_entry)
	if OnlineService.is_connected_to_server():
		_run_queued_action()
	elif OnlineService.ensure_connected(_name.text):
		_status.text = queued_status_text(_queued_action, false)
	else:
		_queued_action = {}
		_status.text = "Not connected. Enter your server's address below, then tap CONNECT."


## CLASSIC, QUICK, 1 KILL WIN or SNAKE LUDO, with how many are playing it right now.
func _game_button(id: String) -> Button:
	var pill := Button.new()
	pill.name = "Game" + id.capitalize()
	pill.focus_mode = Control.FOCUS_NONE
	pill.custom_minimum_size = Vector2(0, 80)
	pill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 0)
	stack.add_child(UIKit.title(str(GAME_TITLES[id]).to_upper(), 19, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	var count := UIKit.label("", 14, Color("7ff0bd"), HORIZONTAL_ALIGNMENT_CENTER)
	stack.add_child(count)
	UIKit.ignore_mouse_recursive(stack)
	pill.add_child(stack)
	pill.pressed.connect(_select_game.bind(id))
	UIKit.add_press_feedback(pill)
	_game_buttons[id] = pill
	_game_counts[id] = count
	return pill


## PLAY WITH FRIENDS: make a private room, invite from your friends list, or type a code.
func _friends_section() -> Control:
	var card := UIKit.card(Palette.PANEL, 24, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(UIKit.section_label("PLAY WITH FRIENDS"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var create := UIKit.button("CREATE ROOM", UIKit.ButtonKind.SECONDARY, 62)
	create.name = "CreateRoom"
	create.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The play picker asks how many players and which game, as it does from Home.
	create.pressed.connect(func() -> void:
		AppState.pending_play = {"kind": PlayChoices.FRIENDS, "count": 4, "variation": OnlineService.picked_game}
		SceneRouter.goto("play"))
	row.add_child(create)
	_friends_button = UIKit.button("FRIENDS", UIKit.ButtonKind.SECONDARY, 62)
	_friends_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_friends_button.pressed.connect(SceneRouter.goto.bind("friends"))
	row.add_child(_friends_button)
	box.add_child(row)
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 10)
	_code = _line_edit("Have a code? Type it here")
	_code.max_length = 8
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code.text_submitted.connect(func(_text: String) -> void: _join_by_code())
	join_row.add_child(_code)
	var join := UIKit.button("JOIN", UIKit.ButtonKind.PRIMARY, 56)
	join.custom_minimum_size.x = 130
	join.pressed.connect(_join_by_code)
	join_row.add_child(join)
	box.add_child(join_row)
	card.add_child(box)
	_friends_card = card
	return card


## Searching for players: the seats fill up, then the match starts by itself.
func _search_section() -> Control:
	var card := UIKit.card(Color("163563"), 28, 24)
	card.name = "SearchCard"
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 30)
	var title := UIKit.title("FINDING PLAYERS", 40, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	title.add_theme_color_override("font_outline_color", Color("5a3200"))
	title.add_theme_constant_override("outline_size", 6)
	box.add_child(title)
	_search_title = UIKit.label("", 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_search_title)
	_search_seats = _seats_grid()
	box.add_child(_search_seats)
	_search_note = UIKit.label("", 22, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_search_note)
	_cancel_button = UIKit.button("CANCEL", UIKit.ButtonKind.SECONDARY, 72)
	_cancel_button.name = "CancelSearch"
	_cancel_button.pressed.connect(_cancel_search)
	box.add_child(_cancel_button)
	card.add_child(box)
	_search_card = card
	return card


## Friends searching together go back to their team; anyone else goes back to the tiles.
func _cancel_search() -> void:
	if _party == "searching":
		OnlineService.party_cancel()
	else:
		OnlineService.leave_room()


func _process(_delta: float) -> void:
	if _view != "search":
		return
	_search_note.text = search_note(_bots_at_ms, Time.get_ticks_msec())


## The countdown line while searching. Bots take empty seats at `bots_at_ms` (-1: never).
static func search_note(bots_at_ms: int, now_ms: int) -> String:
	if bots_at_ms < 0:
		return "The match starts when everyone is here."
	var left := ceili((bots_at_ms - now_ms) / 1000.0)
	return "Starting with bots in %d s if nobody joins" % left if left > 0 else "Starting..."


func _show_search(room: Dictionary) -> void:
	var left: Variant = room.get("bot_fill_ms_left")
	_bots_at_ms = Time.get_ticks_msec() + int(left) if left != null else -1
	_search_title.text = game_line(room) if _party.is_empty() else party_text(room, OnlineService.player_id)
	_fill_seats(_search_seats, room, false)
	_set_view("search")


## The game id behind a room's or an action's flags.
static func game_of(flags: Dictionary) -> String:
	if bool(flags.get("quick_game", false)):
		return "quick"
	if bool(flags.get("snakes_game", false)):
		return "snakes_ladders"
	return "kill" if bool(flags.get("kill_game", false)) else "classic"


## "4 players  •  Classic"
static func game_line(room: Dictionary) -> String:
	var game := "Team Up 2 vs 2" if bool(room.get("team", false)) else str(GAME_TITLES[game_of(room)])
	var line := "%d players  •  %s" % [int(room.get("player_count", (room.get("players", []) as Array).size())), game]
	var entry := int(room.get("entry", 0))
	if entry > 0:
		line += "\nEntry %s coins, paid when the match starts\nWinner gets %s" % [group_digits(entry), group_digits(int(room.prizes.first))]
	return line


func _seats_grid() -> GridContainer:
	var grid := GridContainer.new()
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 16)
	return grid


## One picture per seat, you first; in a room each says whether they are ready.
func _fill_seats(row: GridContainer, room: Dictionary, show_ready: bool) -> void:
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	var seats: Array = (room.get("players", []) as Array).filter(func(p: Variant) -> bool: return p is Dictionary)
	var free_seats := int(room.get("player_count", 0)) - seats.size()
	if free_seats < 0:
		free_seats = (room.get("players", []) as Array).size() - seats.size()
	seats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("player_id", "")) == OnlineService.player_id and str(b.get("player_id", "")) != OnlineService.player_id)
	for p in seats:
		var me := str(p.get("player_id", "")) == OnlineService.player_id
		var mark := ""
		var tint := Palette.TEXT_MUTED
		if not bool(p.get("connected", true)):
			mark = "OFFLINE"
		elif show_ready:
			var ready := bool(p.get("ready", false))
			mark = "READY" if ready else "NOT READY"
			tint = Color("7ff0bd") if ready else Palette.TEXT_MUTED
		row.add_child(LobbyKit.seat_spot(int(p.get("seat", 0)), "You" if me else str(p.get("display_name", "Player")), mark, tint, AppState.token_look if me else str(p.get("look", "classic"))))
	# Up to four stand side by side; five and six take two rows of three.
	var total := seats.size() + free_seats
	row.columns = clampi(total, 1, 4) if total <= 4 else 3
	for i in free_seats:
		row.add_child(LobbyKit.seat_spot(0, ""))
	_apply_visual_density(row)


## Your room or team: seats, the code to share, and the one or two things to do next.
func _room_section() -> Control:
	var card := UIKit.card(Color("163563"), 28, 20)
	card.name = "RoomCard"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	_room_title = UIKit.title("YOUR ROOM", 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	_room_title.add_theme_color_override("font_outline_color", Color("5a3200"))
	_room_title.add_theme_constant_override("outline_size", 6)
	box.add_child(_room_title)
	_room_info = UIKit.label("", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_room_info)
	_room_seats = _seats_grid()
	box.add_child(_room_seats)
	var code_row := HBoxContainer.new()
	code_row.alignment = BoxContainer.ALIGNMENT_CENTER
	code_row.add_theme_constant_override("separation", 14)
	_code_label = UIKit.title("", 34, Palette.TEXT)
	code_row.add_child(_code_label)
	_copy_code_button = UIKit.button("COPY", UIKit.ButtonKind.GHOST, 50)
	_copy_code_button.custom_minimum_size.x = 100
	_copy_code_button.pressed.connect(_copy_room_code)
	code_row.add_child(_copy_code_button)
	box.add_child(code_row)
	_share_button = UIKit.button("SHARE INVITE", UIKit.ButtonKind.PRIMARY, 72)
	_share_button.name = "ShareInviteButton"
	_share_button.pressed.connect(_share_invite)
	_start_button = UIKit.button("START MATCH", UIKit.ButtonKind.PRIMARY, 72)
	_start_button.pressed.connect(_on_start_pressed)
	_ready_button = UIKit.button("I'M READY", UIKit.ButtonKind.PRIMARY, 72)
	_ready_button.pressed.connect(func() -> void: OnlineService.set_ready(not _my_ready))
	_leave_button = UIKit.button("LEAVE ROOM", UIKit.ButtonKind.GHOST, 54)
	_leave_button.pressed.connect(OnlineService.leave_room)
	for button in [_start_button, _ready_button, _share_button, _leave_button]:
		box.add_child(button)
	card.add_child(box)
	_room_card = card
	return card


## Friends and people you played with lately who are online, each with a one-tap INVITE.
## The server names nobody else. Hidden when none of them is online.
func _players_section() -> Control:
	var card := UIKit.card(Palette.PANEL, 24, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.add_child(UIKit.section_label("FRIENDS AND RECENT PLAYERS"))
	_players_box = VBoxContainer.new()
	_players_box.add_theme_constant_override("separation", 8)
	box.add_child(_players_box)
	card.add_child(box)
	_players_card = card
	_render_players([])
	return card


func _select_game(game_id: String) -> void:
	if not GAMES.has(game_id):
		game_id = "classic"
	OnlineService.picked_game = game_id
	_game_note.text = str(GAMES[game_id])
	for id in _game_buttons:
		var on: bool = id == game_id
		var normal := UIKit.raised_style(Color("2a3f8f") if on else Color("1a2a5e"), 24, false, 6)
		var pressed := UIKit.raised_style(Color("2a3f8f") if on else Color("1a2a5e"), 24, true, 6)
		if on:
			for style in [normal, pressed]:
				style.border_color = Palette.GOLD_TOP
				style.border_width = 3.0
				style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.35)
		UIKit.style_raised_button(_game_buttons[id], normal, pressed)
	_refresh_tiles()
	_apply_mode_counts(OnlineService.mode_counts)


## The line under each tile: the game, or what the winner gets at the coin table picked.
## Team Up is always free.
func _refresh_tiles() -> void:
	var entry := OnlineService.picked_entry
	var counts := PlayChoices.counts(OnlineService.picked_game)
	for id in ["2", "3", "4", "5", "6"]:
		_player_tiles[id].visible = int(id) in counts
		var game := str(GAME_TITLES[OnlineService.picked_game])
		if PlayChoices.is_long(OnlineService.picked_game, int(id)):
			game += ", long match"
		(_player_tiles[id].find_child("Subtitle", true, false) as Label).text = game if entry <= 0 else "Win %s coins" % group_digits(int(Rewards.entry_prizes(entry, int(id)).first))
	# Team Up is Ludo only.
	(_player_tiles["team_up"].get_parent() as Control).visible = OnlineService.picked_game != PlayChoices.SNAKE
	(_player_tiles["team_up"].find_child("Subtitle", true, false) as Label).text = "2 vs 2" if entry <= 0 else "2 vs 2, free"
	(_player_tiles["friends"].find_child("Subtitle", true, false) as Label).text = "with a friend" if entry <= 0 else "friend, free"


func _apply_mode_counts(modes: Dictionary) -> void:
	for id in _game_counts:
		var label: Label = _game_counts[id]
		label.text = players_count_text(modes, id)
		label.visible = not label.text.is_empty()


## The room's main button: find opponents for a full team, else start the friends' match.
func _on_start_pressed() -> void:
	if _party == "ready":
		OnlineService.party_search()
	else:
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
	# Only builds without a built-in server (and developers) see the address card.
	_server_box.visible = _view == "hub" and (_url.visible or (not live and not OnlineService.is_connecting()))
	if not live:
		_online_label.text = "Offline"
		_render_players([])


func _refresh_account() -> void:
	var signed_in := OnlineService.is_signed_in()
	_account_button.visible = not signed_in
	_name.editable = not signed_in
	if signed_in:
		_account_label.text = str(OnlineService.account.get("display_name", ""))
		_name.text = str(OnlineService.account.get("display_name", _name.text))
		hide_login()
	else:
		_account_label.text = "%s (guest)" % _name.text.strip_edges()


func _on_connection_changed(connected: bool, detail: String) -> void:
	_status.text = "" if connected else detail
	if connected:
		OnlineService.request_online_players()
		_join_from_invite_link()
		_run_queued_action()
	else:
		_party = ""
		_room_status = ""
		_active_room_code = ""
		_set_view("hub")
	_refresh_connection_ui()


func _on_presence(count: int, players: Array) -> void:
	_apply_mode_counts(OnlineService.mode_counts)
	_online_label.text = "%s online" % group_digits(count)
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
	# Shown while an invite makes sense: not during a search, nor in a full room.
	_players_card.visible = not others.is_empty() and (_view == "hub" or (_view == "room" and _room_has_space))
	# Players who can join now come first, friends before recent players.
	var rank := func(p: Dictionary) -> int: return (0 if str(p.get("status", "")) == "online" else 2) + (0 if str(p.get("relation", "")) == "friend" else 1)
	others.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return rank.call(a) < rank.call(b))
	others = others.slice(0, SHOWN_PLAYERS)
	# Without a room, INVITE makes one for the two of you first.
	var can_invite := _view == "hub" or _room_has_space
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
		var relation := str({"friend": "Friend  •  ", "recent": "Played with lately  •  "}.get(str(p.get("relation", "")), ""))
		texts.add_child(UIKit.label(relation + str(STATUS_TEXT.get(status, "Online")), 13, Palette.TEXT_MUTED))
		row.add_child(texts)
		var invite := UIKit.button("INVITE", UIKit.ButtonKind.SECONDARY, 44)
		invite.custom_minimum_size.x = 104
		invite.disabled = not can_invite or status != "online"
		invite.pressed.connect(OnlineService.invite_friend.bind({"player_id": p.get("player_id")}))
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
			_status.text = ""
			_entry.refresh()
			_refresh_tiles()
		"AUTH_OK", "SOCIAL_LINKED":
			if OnlineService.is_signed_in():
				show_toast("Signed in as %s." % str(OnlineService.account.get("display_name", "")))
		"INVITE":
			_show_invite()
		"INVITE_SENT":
			show_toast(("Your invite is on %s's phone." if bool(message.get("on_phone", false)) else "Invite sent to %s.") % str(message.get("display_name", "player")))
		"INVITE_DECLINED":
			show_toast("%s can't play right now." % str(message.get("display_name", "The player")))
		"ROOM_CREATED", "ROOM_SNAPSHOT", "MATCHMAKING_STATUS", "RESYNC", "PARTY_UPDATE":
			_show_invite()
			var room: Dictionary = message.get("room", {})
			if not room.is_empty() and room.get("tournament_id") == null:
				_show_room(room)
			if kind == "PARTY_UPDATE":
				_status.text = "Your partner left. Share your team code to team up again." if str(message.get("reason", "")) == "PARTNER_LEFT" else "Search stopped. Tap FIND OPPONENTS when you are both ready."
		"LEFT_ROOM", "ROOM_CLOSED":
			var was_searching := _view == "search"
			_party = ""
			_room_status = ""
			_active_room_code = ""
			_set_view("hub")
			_status.text = "The room expired." if kind == "ROOM_CLOSED" else ("Search cancelled." if was_searching else "You left the room.")
			_render_players(OnlineService.online_players)
		"MATCH_COMPLETED":
			_status.text = "Match result saved on the server."


func _show_room(room: Dictionary) -> void:
	_room_status = str(room.get("status", ""))
	if _room_status == "PLAYING":
		return
	_party = party_state(room, OnlineService.player_id)
	_is_host = str(room.get("host_id", "")) == OnlineService.player_id
	_active_room_code = str(room.get("code", ""))
	var seats: Array = room.get("players", [])
	_room_has_space = seats.any(func(p: Variant) -> bool: return p == null)
	var lobby := _room_status == "LOBBY"
	if lobby and bool(room.get("quick", false)):
		_status.text = ""
		_show_search(room)
		_render_players(OnlineService.online_players)
		return
	_set_view("room")
	_fill_seats(_room_seats, room, lobby and _party.is_empty())
	_code_label.text = _active_room_code
	_copy_code_button.disabled = _active_room_code.is_empty()
	var can_share := can_share_invite(room, OnlineService.player_id)
	_share_button.visible = can_share
	(_code_label.get_parent() as Control).visible = can_share
	if not _party.is_empty():
		_show_party(room)
		return
	_room_title.text = "YOUR ROOM"
	_leave_button.text = "LEAVE ROOM"
	_my_ready = bool(member_of(room, OnlineService.player_id).get("ready", false))
	var all_ready := not _room_has_space and seats.all(func(p: Variant) -> bool: return p is Dictionary and bool(p.get("ready", false)))
	_room_info.text = game_line(room)
	if bool(room.get("quick_game", false)):
		_room_info.text += "\n" + QUICK_ROOM_TEXT
	elif bool(room.get("kill_game", false)):
		_room_info.text += "\n" + KILL_ROOM_TEXT
	elif bool(room.get("snakes_game", false)):
		_room_info.text += "\n" + SNAKES_ROOM_TEXT
	# Only what you can do now: say you are ready, or (as the host, with everyone ready) start.
	_ready_button.visible = lobby and not _my_ready
	_ready_button.text = "I'M READY"
	_start_button.visible = lobby and _is_host and _my_ready and not _room_has_space
	_start_button.text = "START MATCH"
	_start_button.disabled = not all_ready
	if not lobby:
		_status.text = "Match finished. Leave the room to play again."
	elif _room_has_space:
		_status.text = "Share the invite, or invite a player below."
	elif all_ready:
		_status.text = "Everyone is ready. Start the match!" if _is_host else "Waiting for the host to start."
	else:
		_status.text = "Waiting for everyone to be ready."
	_render_players(OnlineService.online_players)


## Your team of two: share the code, then find opponents when your partner is here.
func _show_party(room: Dictionary) -> void:
	_room_has_space = _party == "waiting" and partner_of(room, OnlineService.player_id).is_empty()
	_room_title.text = "YOUR TEAM"
	_room_info.text = party_text(room, OnlineService.player_id)
	# Only the two of you: the opponents are found later.
	_fill_seats(_room_seats, {"player_count": 2, "players": room.get("players", [])}, false)
	_ready_button.visible = false
	_start_button.visible = _party == "ready"
	_start_button.text = "FIND OPPONENTS"
	_start_button.disabled = false
	_leave_button.text = "LEAVE TEAM"
	if _party == "ready":
		_status.text = ""
	elif _room_has_space:
		_status.text = "Waiting for your partner."
	else:
		_status.text = "Your partner is offline. Waiting for them to come back."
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
	return Language.say(InviteLink.message_for(_active_room_code, link, _party == "waiting"))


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


## Shows the tiles ("hub"), the search or the room; the rest stays out of the way.
func _set_view(view: String) -> void:
	_view = view
	_search_card.visible = view == "search"
	_room_card.visible = view == "room"
	_picker.visible = view == "hub"
	_friends_card.visible = view == "hub"
	_server_box.visible = view == "hub" and _url.visible
	_nav.visible = view == "hub"
	_render_players(OnlineService.online_players)
	_fit_layout()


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
	if str(_queued_action.get("kind", "")) == "quick" and not bool(_queued_action.get("team", false)):
		_select_game(game_of(_queued_action))
	if str(_queued_action.get("kind", "")) == "join":
		_code.text = str(_queued_action.get("code", ""))
	if not OnlineService.server_url().is_empty():
		_status.text = queued_status_text(_queued_action, false)
	_run_queued_action()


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
	var entry := int(_queued_action.get("entry", 0))
	if entry > 0:
		# Coins first: the account's saved coins, and any prize still waiting, are loaded.
		if OnlineService.is_signed_in() and not OnlineService.cloud_ready:
			return
		var problem := OnlineService.entry_problem(entry)
		if not problem.is_empty():
			_queued_action = {}
			_status.text = ""
			show_toast(problem)
			return
	var action := _queued_action
	_queued_action = {}
	match str(action.get("kind", "")):
		"party":
			OnlineService.create_party()
		"room":
			OnlineService.create_room(int(action.get("count", 4)), bool(action.get("team", false)), bool(action.get("quick_game", false)), bool(action.get("kill_game", false)), bool(action.get("snakes_game", false)))
		"join":
			OnlineService.join_room(str(action.get("code", "")))
		"quick":
			OnlineService.quick_match(int(action.get("count", 4)), bool(action.get("team", false)), bool(action.get("quick_game", false)), bool(action.get("kill_game", false)), int(action.get("entry", 0)), bool(action.get("snakes_game", false)))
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


func handle_back() -> void:
	_queued_action = {}
	if _view == "search" and not is_login_visible():
		_cancel_search()
		return
	if is_login_visible():
		hide_login()
	SceneRouter.goto("home")
