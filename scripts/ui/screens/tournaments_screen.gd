extends BaseScreen
## Free-entry online tournaments: browse, register/withdraw, follow the bracket,
## and see the leaderboard. Matches start automatically when a round is ready.

const STATUS_TEXT := {
	"REGISTRATION": "Registration open",
	"IN_PROGRESS": "In progress",
	"COMPLETED": "Finished",
	"CANCELLED": "Cancelled",
}

var _status: Label
var _list_box: VBoxContainer
var _detail_card: Control
var _detail_box: VBoxContainer
var _leaderboard_box: VBoxContainer
var _selected_id := ""


func build() -> void:
	add_header("Tournaments")
	content.add_child(UIKit.label("Single-elimination Classic Ludo cups. Free to enter — no entry fees or cash prizes. Your matches start automatically when your round is ready.", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	_status = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	var refresh := UIKit.button("REFRESH", UIKit.ButtonKind.SECONDARY, 52)
	refresh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh.pressed.connect(_refresh_all)
	actions.add_child(refresh)
	var account := UIKit.button("ACCOUNT", UIKit.ButtonKind.SECONDARY, 52)
	account.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	account.pressed.connect(SceneRouter.goto.bind("account"))
	actions.add_child(account)
	content.add_child(actions)

	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 10)
	content.add_child(_list_box)

	_detail_card = UIKit.card(Color("163563"), 20, 14)
	_detail_box = VBoxContainer.new()
	_detail_box.add_theme_constant_override("separation", 6)
	_detail_card.add_child(_detail_box)
	_detail_card.visible = false
	content.add_child(_detail_card)

	var board_card := UIKit.card(Palette.PANEL, 18, 12)
	var board := VBoxContainer.new()
	board.add_theme_constant_override("separation", 6)
	board.add_child(UIKit.label("LEADERBOARD", 13, Palette.TEXT_MUTED))
	_leaderboard_box = VBoxContainer.new()
	_leaderboard_box.add_theme_constant_override("separation", 4)
	board.add_child(_leaderboard_box)
	board_card.add_child(board)
	content.add_child(board_card)

	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh_all())
	_render_list([])
	if OnlineService.is_connected_to_server():
		_refresh_all()
	elif OnlineService.ensure_connected():
		_status.text = "Connecting to the online server..."
	else:
		_status.text = "Set the server address on the Online screen to see tournaments."


func _refresh_all() -> void:
	if not OnlineService.is_connected_to_server():
		_status.text = "Not connected to the online server."
		return
	_status.text = "" if OnlineService.is_signed_in() else "Sign in to enter tournaments. Guests can watch the brackets."
	OnlineService.list_tournaments()
	OnlineService.request_leaderboard()
	if not _selected_id.is_empty():
		OnlineService.tournament_detail(_selected_id)


func _on_connection_changed(connected: bool, detail: String) -> void:
	_status.text = detail
	if connected:
		_refresh_all()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"ERROR":
			_status.text = OnlineService.error_text(message)
		"TOURNAMENT_LIST":
			_render_list(message.get("tournaments", []))
		"TOURNAMENT_UPDATE":
			var t: Dictionary = message.get("tournament", {})
			if _selected_id.is_empty() or str(t.get("tournament_id", "")) == _selected_id:
				_selected_id = str(t.get("tournament_id", ""))
				_render_detail(t)
			OnlineService.list_tournaments()
		"LEADERBOARD":
			_render_leaderboard(message.get("entries", []))


func _render_list(items: Array) -> void:
	for child in _list_box.get_children():
		child.queue_free()
	if items.is_empty():
		_list_box.add_child(UIKit.label("No tournaments to show yet." if OnlineService.is_connected_to_server() else "Connect to load tournaments.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		return
	for t in items:
		if t is Dictionary:
			_list_box.add_child(_tournament_card(t))


func _tournament_card(t: Dictionary) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var status := str(t.get("status", ""))
	var title := UIKit.title("🏆  " + str(t.get("name", "Tournament")), 20, Color("ffe17a") if status == "REGISTRATION" else Palette.TEXT)
	box.add_child(title)
	var info := "%s  •  %d/%d players" % [STATUS_TEXT.get(status, status), int(t.get("entrant_count", 0)), int(t.get("capacity", 0))]
	if t.get("starts_at") != null:
		info += "  •  starts %s" % _local_time(str(t.starts_at))
	elif status == "REGISTRATION":
		info += "  •  starts when full"
	box.add_child(UIKit.label(info, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	if t.get("champion_name") != null:
		box.add_child(UIKit.label("Champion: %s" % str(t.champion_name), 16, Palette.ACCENT))
	if bool(t.get("registered", false)):
		box.add_child(UIKit.label("You are registered.", 15, Color("38d39f")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var tournament_id := str(t.get("tournament_id", ""))
	if status == "REGISTRATION":
		var registered := bool(t.get("registered", false))
		var join := UIKit.button("WITHDRAW" if registered else "REGISTER", UIKit.ButtonKind.SECONDARY if registered else UIKit.ButtonKind.PRIMARY, 50)
		join.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		join.pressed.connect(_toggle_registration.bind(tournament_id, registered))
		row.add_child(join)
	var view := UIKit.button("BRACKET", UIKit.ButtonKind.GHOST, 50)
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.pressed.connect(func() -> void:
		_selected_id = tournament_id
		OnlineService.tournament_detail(tournament_id))
	row.add_child(view)
	box.add_child(row)
	card.add_child(box)
	return card


func _toggle_registration(tournament_id: String, registered: bool) -> void:
	if not OnlineService.is_connected_to_server():
		_status.text = "Not connected to the online server."
		return
	if not registered and not OnlineService.is_signed_in():
		_status.text = "Sign in or create an account to enter tournaments."
		SceneRouter.goto("account")
		return
	_selected_id = tournament_id
	if registered:
		OnlineService.tournament_withdraw(tournament_id)
	else:
		OnlineService.tournament_register(tournament_id)
		_status.text = "Registered! Stay online — your first match starts automatically."


static func round_name(index: int, total: int) -> String:
	var from_end := total - index
	if from_end == 1:
		return "Final"
	if from_end == 2:
		return "Semi-finals"
	if from_end == 3:
		return "Quarter-finals"
	return "Round %d" % (index + 1)


func _render_detail(t: Dictionary) -> void:
	for child in _detail_box.get_children():
		child.queue_free()
	_detail_card.visible = true
	_detail_box.add_child(UIKit.title(str(t.get("name", "Tournament")), 22))
	var status := str(t.get("status", ""))
	_detail_box.add_child(UIKit.label(STATUS_TEXT.get(status, status), 15, Palette.TEXT_MUTED))
	if status == "CANCELLED" and t.get("cancel_reason") != null:
		_detail_box.add_child(UIKit.label("Reason: %s" % str(t.cancel_reason).replace("_", " ").to_lower(), 15, Palette.TEXT_MUTED))
	var rounds: Array = t.get("rounds", [])
	if rounds.is_empty():
		var names: Array[String] = []
		for e in t.get("entrants", []):
			names.append(str(e.get("display_name", "?")))
		_detail_box.add_child(UIKit.label("Players: " + (", ".join(names) if not names.is_empty() else "none yet"), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		return
	for i in rounds.size():
		_detail_box.add_child(UIKit.label(round_name(i, rounds.size()).to_upper(), 13, Palette.TEXT_MUTED))
		for m in rounds[i]:
			_detail_box.add_child(UIKit.label(_match_line(m), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
	if t.get("champion_name") != null:
		_detail_box.add_child(UIKit.title("Champion: %s" % str(t.champion_name), 20, Palette.ACCENT))
		if t.get("runner_up_name") != null:
			_detail_box.add_child(UIKit.label("Runner-up: %s" % str(t.runner_up_name), 16, Palette.TEXT_MUTED))


func _match_line(m: Dictionary) -> String:
	var names: Array[String] = []
	for p in m.get("players", []):
		names.append(str(p.get("display_name", "?")) if p is Dictionary else ("bye" if str(m.get("result", "")) == "bye" else "TBD"))
	var line := "  vs  ".join(names)
	match str(m.get("status", "")):
		"COMPLETED":
			var how := str(m.get("result", ""))
			line += "  →  %s%s" % [str(m.get("winner_name", "?")), "" if how == "completed" else " (%s)" % how]
		"PLAYING":
			line += "  •  playing now"
		"PENDING":
			line += "  •  starting"
	return line


func _render_leaderboard(entries: Array) -> void:
	for child in _leaderboard_box.get_children():
		child.queue_free()
	if entries.is_empty():
		_leaderboard_box.add_child(UIKit.label("No ranked players yet. Signed-in players appear here after their first online match.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		return
	for e in entries:
		var line := "%d.  %s  —  %d cup%s, %d win%s" % [int(e.get("rank", 0)), str(e.get("display_name", "?")), int(e.get("tournament_wins", 0)), "" if int(e.get("tournament_wins", 0)) == 1 else "s", int(e.get("wins", 0)), "" if int(e.get("wins", 0)) == 1 else "s"]
		var mine := str(e.get("player_id", "")) == str(OnlineService.account.get("account_id", "-"))
		_leaderboard_box.add_child(UIKit.label(line, 16, Palette.ACCENT if mine else Palette.TEXT))


## Formats an ISO UTC time in the device's local time.
static func _local_time(iso: String) -> String:
	var unix := Time.get_unix_time_from_datetime_string(iso.split(".")[0].replace("Z", ""))
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local := Time.get_datetime_dict_from_unix_time(int(unix) + bias)
	return "%02d/%02d %02d:%02d" % [int(local.day), int(local.month), int(local.hour), int(local.minute)]


func handle_back() -> void:
	SceneRouter.goto("online")
