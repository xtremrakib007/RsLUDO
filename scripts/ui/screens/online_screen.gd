extends BaseScreen
## Online hub for Classic Ludo: connection, account status, quick match,
## private rooms, players online (with invites) and links to tournaments.

const STATUS_TEXT := {"online": "Online", "in_room": "In a room", "playing": "Playing", "in_tournament": "In a tournament"}
## The match-size choice for Team Up (4 players, 2 vs 2).
const TEAM_UP_ID := 104

var _url: LineEdit
var _name: LineEdit
var _code: LineEdit
var _count: OptionButton
var _status: Label
var _connect_button: Button
var _account_label: Label
var _account_button: Button
var _online_label: Label
var _invite_card: Control
var _invite_label: Label
var _play_card: Control
var _room_card: Control
var _room_info: Label
var _ready_button: Button
var _start_button: Button
var _copy_code_button: Button
var _leave_button: Button
var _team_friend_button: Button
var _team_friend_hint: Label
## Where this player's Team Up party stands (see party_state).
var _party := ""
var _players_box: VBoxContainer
var _active_room_code := ""
var _room_status := ""
var _room_has_space := false
var _is_host := false
var _my_ready := false


func build() -> void:
	add_header("Online Ludo")
	content.add_child(UIKit.label("Play Classic Ludo with friends, invite players who are online, or join a tournament.", 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	content.add_child(_account_card())
	content.add_child(_server_card())
	content.add_child(_invite_banner())
	content.add_child(_play_section())
	content.add_child(_room_section())
	content.add_child(_players_section())
	var tournaments := UIKit.button("TOURNAMENTS", UIKit.ButtonKind.SECONDARY, 60)
	tournaments.pressed.connect(SceneRouter.goto.bind("tournaments"))
	content.add_child(tournaments)

	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.message_received.connect(_on_message)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh_account())
	OnlineService.presence_changed.connect(_on_presence)
	_refresh_account()
	_refresh_connection_ui()
	if OnlineService.is_connected_to_server():
		_status.text = "Connected to the online server."
		OnlineService.request_online_players()
		if not OnlineService.room_snapshot.is_empty():
			_show_room(OnlineService.room_snapshot)
	elif not OnlineService.server_url().is_empty() and OnlineService.ensure_connected(_name.text):
		_status.text = "Connecting..."
	_show_invite()
	# New visitors who are not signed in start on the sign-in / sign-up page.
	if OnlineService.wants_sign_in_first():
		SceneRouter.goto.call_deferred("account")


## Status line while a random match fills up, e.g. "Searching for players: 2 of 4 found...".
static func searching_text(room: Dictionary) -> String:
	var seats: Array = room.get("players", [])
	var found := seats.filter(func(p: Variant) -> bool: return p != null).size()
	return "Searching for players: %d of %d found. The match starts when everyone is here." % [found, int(room.get("player_count", seats.size()))]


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
			return "Your team code: %s\nSend it to your friend. They type it under JOIN A FRIEND (or tap JOIN on your invite). Then you search for opponents together." % str(room.get("code", ""))
		"ready":
			return "%s is your partner. You play %s.\nTap FIND OPPONENTS to play 2 vs 2 against random players." % [partner_name, colours]
	var found := (room.get("players", []) as Array).filter(func(p: Variant) -> bool: return p != null).size()
	return "You and %s are searching for opponents: %d of 4 players found. You play %s." % [partner_name, found, colours]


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
	_connect_button = UIKit.button("CONNECT", UIKit.ButtonKind.PRIMARY, 60)
	_connect_button.pressed.connect(_toggle_connection)
	box.add_child(_connect_button)
	var hint := "Not connected. Tap CONNECT to go online." if not OnlineService.server_url().is_empty() else "Not connected. Enter your deployed server address."
	_status = UIKit.label(hint, 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_status)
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


func _play_section() -> Control:
	var card := UIKit.card(Palette.PANEL, 18, 12)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(UIKit.label("MATCH SIZE", 13, Palette.TEXT_MUTED))
	_count = OptionButton.new()
	_count.add_item("2 Players", 2)
	_count.add_item("3 Players", 3)
	_count.add_item("4 Players", 4)
	_count.add_item("4 Players • Team Up 2 vs 2", TEAM_UP_ID)
	_count.custom_minimum_size.y = 54
	_count.item_selected.connect(func(_index: int) -> void: _refresh_team_friend())
	box.add_child(_count)
	var actions := GridContainer.new()
	actions.columns = 2
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", 10)
	var quick := UIKit.button("QUICK MATCH", UIKit.ButtonKind.PRIMARY, 58)
	quick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quick.pressed.connect(func() -> void:
		OnlineService.quick_match(_player_count(), _team_up())
		_status.text = "Looking for players...")
	actions.add_child(quick)
	var create := UIKit.button("CREATE ROOM", UIKit.ButtonKind.SECONDARY, 58)
	create.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create.pressed.connect(func() -> void: OnlineService.create_room(_player_count(), _team_up()))
	actions.add_child(create)
	box.add_child(actions)
	# Team Up only: team up with a friend by code, then find two opponents together.
	_team_friend_button = UIKit.button("TEAM UP WITH A FRIEND", UIKit.ButtonKind.SECONDARY, 58)
	_team_friend_button.pressed.connect(OnlineService.create_party)
	box.add_child(_team_friend_button)
	_team_friend_hint = UIKit.label("Get a team code for your friend. When they join, you both search and play 2 vs 2 against random players.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	box.add_child(_team_friend_hint)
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
	_play_card = card
	_refresh_team_friend()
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
	_copy_code_button = UIKit.button("COPY CODE", UIKit.ButtonKind.SECONDARY, 56)
	_copy_code_button.pressed.connect(_copy_room_code)
	_leave_button = UIKit.button("LEAVE ROOM", UIKit.ButtonKind.GHOST, 56)
	_leave_button.pressed.connect(OnlineService.leave_room)
	for button in [_ready_button, _start_button, _copy_code_button, _leave_button]:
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


func _player_count() -> int:
	return player_count_for_choice(_count.get_selected_id())


static func player_count_for_choice(choice_id: int) -> int:
	return 4 if choice_id == TEAM_UP_ID else choice_id


func _team_up() -> bool:
	return _count.get_selected_id() == TEAM_UP_ID


func _refresh_team_friend() -> void:
	_team_friend_button.visible = _team_up()
	_team_friend_hint.visible = _team_up()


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
	_play_card.modulate.a = 1.0 if live else 0.55
	if not live:
		_online_label.text = "Offline"
		_render_players([])


func _refresh_account() -> void:
	if OnlineService.is_signed_in():
		var stats: Dictionary = OnlineService.account.get("stats", {})
		_account_label.text = "Signed in as %s" % str(OnlineService.account.get("display_name", ""))
		_online_label.text = "Wins %d • Games %d • Cups %d" % [int(stats.get("wins", 0)), int(stats.get("games_played", 0)), int(stats.get("tournament_wins", 0))]
		_account_button.text = "ACCOUNT"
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
	else:
		_room_card.visible = false


func _on_presence(count: int, players: Array) -> void:
	if not OnlineService.is_signed_in():
		_online_label.text = "%d player%s online" % [count, "" if count == 1 else "s"]
	_render_players(players)


func _render_players(players: Array) -> void:
	for child in _players_box.get_children():
		child.queue_free()
	var others := players.filter(func(p: Variant) -> bool: return p is Dictionary and str(p.get("player_id", "")) != OnlineService.player_id)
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
		_players_box.add_child(row)


func _show_invite() -> void:
	var invite := OnlineService.pending_invite
	_invite_card.visible = not invite.is_empty()
	if not invite.is_empty():
		if bool(invite.get("party", false)):
			_invite_label.text = "%s wants you as their Team Up partner (2 vs 2 against random players)." % str(invite.get("from_name", "A player"))
		else:
			_invite_label.text = "%s invited you to a %d-player game." % [str(invite.get("from_name", "A player")), int(invite.get("player_count", 2))]


func _on_message(message: Dictionary) -> void:
	var kind := str(message.get("type", ""))
	match kind:
		"ERROR":
			_status.text = OnlineService.error_text(message)
		"WELCOME":
			_status.text = "Connected. Quick match, create a room, or invite someone online."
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
			_room_card.visible = false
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
	_room_card.visible = true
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


func handle_back() -> void:
	SceneRouter.goto("home")
