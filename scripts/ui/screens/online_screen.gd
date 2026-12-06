extends BaseScreen
## Online connection and private-room lobby for Classic Ludo.
var _url: LineEdit
var _name: LineEdit
var _code: LineEdit
var _count: OptionButton
var _status: Label
var _room_info: Label
var _ready_button: Button
var _start_button: Button\nvar _copy_code_button: Button\nvar _leave_button: Button\nvar _active_room_code := ""
var _is_host := false
var _connected := false

func build() -> void:
	add_header("Online Ludo")
	content.add_child(UIKit.label("Play Classic Ludo with friends or find an opponent online.",18,Palette.TEXT_MUTED,HORIZONTAL_ALIGNMENT_CENTER,true))
	_url = LineEdit.new()
	_url.placeholder_text = "Online server URL (wss://...)"
	_url.text = str(ProjectSettings.get_setting("rsludo/online/server_url",""))
	_url.custom_minimum_size.y = 58
	content.add_child(_field_card("SERVER ADDRESS",_url))
	_name = LineEdit.new()
	_name.placeholder_text = "Your player name"
	_name.text = AppState.guest_name if AppState.has_profile() else "Guest Player"
	_name.custom_minimum_size.y = 58
	content.add_child(_field_card("PLAYER NAME",_name))
	_count = OptionButton.new()
	_count.add_item("2 Players",2)
	_count.add_item("4 Players",4)
	_count.custom_minimum_size.y = 58
	content.add_child(_field_card("MATCH SIZE",_count))
	var connect_button := UIKit.button("CONNECT",UIKit.ButtonKind.PRIMARY,64)
	connect_button.pressed.connect(_connect)
	content.add_child(connect_button)
	_status = UIKit.label("Not connected. Enter your deployed server address.",16,Palette.TEXT_MUTED,HORIZONTAL_ALIGNMENT_CENTER,true)
	content.add_child(_status)
	var actions := GridContainer.new()
	actions.columns = 2
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var create := UIKit.button("CREATE ROOM",UIKit.ButtonKind.SECONDARY,60)
	create.pressed.connect(func(): OnlineService.create_room(_player_count()))
	actions.add_child(create)
	var quick := UIKit.button("QUICK MATCH",UIKit.ButtonKind.SECONDARY,60)
	quick.pressed.connect(func(): OnlineService.quick_match(_player_count()))
	actions.add_child(quick)
	content.add_child(actions)
	_code = LineEdit.new()
	_code.placeholder_text = "Enter friend's room code"
	_code.max_length = 8
	_code.custom_minimum_size.y = 58
	content.add_child(_field_card("JOIN A FRIEND",_code))
	var join := UIKit.button("JOIN ROOM",UIKit.ButtonKind.SECONDARY,58)
	join.pressed.connect(func(): OnlineService.join_room(_code.text))
	content.add_child(join)
	_room_info = UIKit.label("No room joined.",16,Palette.TEXT_MUTED,HORIZONTAL_ALIGNMENT_CENTER,true)
	content.add_child(_room_info)
	_ready_button = UIKit.button("I'M READY",UIKit.ButtonKind.SECONDARY,58)
	_ready_button.pressed.connect(func(): OnlineService.set_ready(true))
	content.add_child(_ready_button)
	_start_button = UIKit.button("START MATCH",UIKit.ButtonKind.PRIMARY,64)
	_start_button.pressed.connect(OnlineService.start_match)
	content.add_child(_start_button)
	_ready_button.disabled = true
	_start_button.disabled = true
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.message_received.connect(_on_message)
	if OnlineService.is_connected_to_server():
		_connected = true
		_status.text = "Connected to online server."

func _field_card(caption: String, field: Control) -> Control:
	var card := UIKit.card(Palette.PANEL,18,12)
	var box := VBoxContainer.new()
	box.add_child(UIKit.label(caption,13,Palette.TEXT_MUTED))
	box.add_child(field)
	card.add_child(box)
	return card

func _player_count() -> int:
	return int(_count.get_selected_id())

func _connect() -> void:
	if _url.text.strip_edges().is_empty():
		_status.text = "Server address is required. Deploy the RsLUDO server and enter its WSS URL."
		return
	var err := OnlineService.connect_server(_url.text,_name.text)
	if err != OK: _status.text = "Could not start connection (error %d)." % err
	else: _status.text = "Connecting..."

func _on_connection_changed(connected: bool, detail: String) -> void:
	_connected = connected
	_status.text = detail
	_ready_button.disabled = not connected
	_start_button.disabled = not connected or not _is_host

func _on_message(message: Dictionary) -> void:
	var kind := str(message.get("type",""))
	if kind == "ERROR":
		_status.text = str(message.get("message","Online request failed.")) + " (" + str(message.get("reason","")) + ")"
	elif kind == "WELCOME":
		_status.text = "Connected as guest. Create a room or find a match."
	elif kind == "RESYNC" and str(message.get("room",{}).get("status","")) == "PLAYING":
		_begin_online_game(message.get("room",{}))
	elif kind in ["ROOM_CREATED","ROOM_SNAPSHOT","MATCHMAKING_STATUS","RESYNC"]:
		var room: Dictionary = message.get("room",{})
		if room.is_empty(): return
		_is_host = str(room.get("host_id","")) == OnlineService.player_id
		_active_room_code = str(room.get("code",""))\n\t\t_copy_code_button.disabled = _active_room_code.is_empty()\n\t\t_leave_button.disabled = false\n\t\tvar lines := ["Room code: %s" % _active_room_code,"Status: %s" % str(room.get("status",""))]
		for player in room.get("players",[]):
			if player == null: lines.append("Waiting for player...")
			else: lines.append("%s — %s" % [str(player.get("display_name","Guest")), "Ready" if player.get("ready",false) else "Not ready"])
		_room_info.text = "\n".join(lines)
		_ready_button.disabled = not _connected or str(room.get("status","")) != "LOBBY"
		var seats: Array = room.get("players",[])
		var all_ready := not seats.is_empty() and seats.all(func(p): return p != null and bool(p.get("ready",false)))
		_start_button.disabled = not _connected or not _is_host or not all_ready or str(room.get("status","")) != "LOBBY"
		_status.text = "Room connected. Share the code with your friend."
	elif kind == "MATCH_STARTED":
		_begin_online_game(message.get("room",OnlineService.room_snapshot))
	elif kind == "MATCH_EVENT":
		_status.text = "Server accepted a match event."
	elif kind == "MATCH_COMPLETED":
		_status.text = "Match result saved on the server."

func _copy_room_code() -> void:\n\tif _active_room_code.is_empty():\n\t\treturn\n\tDisplayServer.clipboard_set(_active_room_code)\n\t_status.text = "Room code copied. Send it to your friend."\n\nfunc _begin_online_game(room: Dictionary) -> void:
	var players: Array = room.get("players",[])
	var count := int(room.get("player_count",players.size()))
	var config := MatchConfig.create(ClassicMode.ID,count)
	if config == null:
		_status.text = "This online room has an unsupported player count."
		return
	OnlineService.local_seat = -1
	for data in players:
		if data == null: continue
		var seat := int(data.get("seat",-1))
		var player := config.player_at_seat(seat)
		if player != null: player.display_name = str(data.get("display_name","Guest"))
		if str(data.get("player_id","")) == OnlineService.player_id:
			OnlineService.local_seat = seat
	if OnlineService.local_seat < 0:
		_status.text = "Could not identify your seat in this match."
		return
	AppState.match_config = config
	OnlineService.room_snapshot = room
	OnlineService.active_match = true
	SceneRouter.goto("game")

func handle_back() -> void:
	SceneRouter.goto("home")
