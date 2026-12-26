extends BaseScreen
## Online cups: ask to join, see your match time and press READY, follow the bracket,
## message the admin, and watch any cup match live. The admin sets up cups on the
## Admin screen (shown here only for the admin's account).

const STATUS_TEXT := {
	"REGISTRATION": "Sign-ups open",
	"IN_PROGRESS": "In progress",
	"COMPLETED": "Finished",
	"CANCELLED": "Cancelled",
}
const REQUEST_TEXT := {
	"pending": "Your request is waiting for the admin.",
	"approved": "You're in this cup.",
	"declined": "The admin declined your request.",
}
const RESULT_TEXT := {
	"walkover": "walkover",
	"forfeit": "opponent left",
	"bye": "bye",
	"no_contest": "nobody came",
}

var _status: Label
var _admin_button: Button
var _my_card: Control
var _my_box: VBoxContainer
var _ready_button: Button
var _countdown: Label
var _live_box: VBoxContainer
var _list_box: VBoxContainer
var _detail_card: Control
var _detail_box: VBoxContainer
var _points_box: VBoxContainer
var _selected_id := ""
## The latest full update for each cup, by id.
var _cups: Dictionary = {}
## The latest list entry for each cup, by id.
var _summaries: Dictionary = {}
var _my_cup_id := ""
## Check-in deadline of your open match (unix seconds), or -1.
var _my_deadline := -1.0
var messages: CupMessages


func build() -> void:
	add_header("Tournaments")
	content.add_child(UIKit.label("Online cups. Ask to join, play your match at its time, and win coins, trophies and cup points. Every cup match can be watched live.", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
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
	_admin_button = UIKit.button("ADMIN", UIKit.ButtonKind.PRIMARY, 52)
	_admin_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_admin_button.pressed.connect(SceneRouter.goto.bind("admin"))
	_admin_button.visible = OnlineService.is_admin()
	actions.add_child(_admin_button)
	content.add_child(actions)

	# Your next cup match: its time, and READY once it opens.
	_my_card = UIKit.card(Color("2a3f8f"), 20, 16)
	_my_box = VBoxContainer.new()
	_my_box.add_theme_constant_override("separation", 8)
	_my_card.add_child(_my_box)
	_my_card.visible = false
	content.add_child(_my_card)

	content.add_child(UIKit.label("LIVE NOW", 13, Palette.TEXT_MUTED))
	_live_box = VBoxContainer.new()
	_live_box.add_theme_constant_override("separation", 8)
	content.add_child(_live_box)

	content.add_child(UIKit.label("CUPS", 13, Palette.TEXT_MUTED))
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
	board.add_child(UIKit.label("CUP POINTS", 13, Palette.TEXT_MUTED))
	board.add_child(UIKit.label("10 for each match won (walkovers too), 20 more for reaching a final, 50 more for winning a cup.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	_points_box = VBoxContainer.new()
	_points_box.add_theme_constant_override("separation", 4)
	board.add_child(_points_box)
	board_card.add_child(board)
	content.add_child(board_card)

	messages = CupMessages.new()
	add_child(messages)

	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void:
		_admin_button.visible = OnlineService.is_admin()
		_refresh_all())
	_render_live([])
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
	_status.text = "" if OnlineService.is_signed_in() else "Sign in to join cups. Everyone can watch."
	OnlineService.list_tournaments()
	OnlineService.request_cup_points()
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
			_admin_button.visible = bool(message.get("is_admin", false)) or OnlineService.is_admin()
			_render_live(message.get("live", []))
			_render_list(message.get("tournaments", []))
			# The details of cups you play in, so "Your match" shows.
			for t in message.get("tournaments", []):
				if t is Dictionary and bool(t.get("registered", false)) and str(t.get("status", "")) == "IN_PROGRESS":
					OnlineService.tournament_detail(str(t.get("tournament_id", "")))
		"TOURNAMENT_UPDATE":
			var t: Dictionary = message.get("tournament", {})
			var cup_id := str(t.get("tournament_id", ""))
			_cups[cup_id] = t
			_render_my_match()
			if _selected_id.is_empty() or cup_id == _selected_id:
				_selected_id = cup_id
				_render_detail(t)
		"TOURNAMENT_CALL", "TOURNAMENT_REQUEST_ANSWERED", "CUP_MESSAGE":
			_refresh_all()
		"TOURNAMENT_POINTS":
			_render_points(message.get("entries", []), message.get("me"))


func _process(_delta: float) -> void:
	if _countdown == null or not is_instance_valid(_countdown) or _my_deadline < 0.0:
		return
	_countdown.text = countdown_text(int(_my_deadline - Time.get_unix_time_from_system()))


## "4:59 left to tap READY", or that the time is up.
static func countdown_text(seconds_left: int) -> String:
	if seconds_left <= 0:
		return "Time is up."
	return "%d:%02d left to tap READY, or you lose by walkover" % [seconds_left / 60, seconds_left % 60]


# --- Your match -------------------------------------------------------------

func _render_my_match() -> void:
	for child in _my_box.get_children():
		child.queue_free()
	_countdown = null
	_ready_button = null
	_my_deadline = -1.0
	var found: Dictionary = {}
	for cup_id in _cups:
		var t: Dictionary = _cups[cup_id]
		if t.get("my_match") is Dictionary and str(t.get("status", "")) == "IN_PROGRESS":
			# An open match comes first.
			if found.is_empty() or str((t.my_match as Dictionary).get("status", "")) == "CHECKIN":
				found = t
	_my_card.visible = not found.is_empty()
	if found.is_empty():
		return
	_my_cup_id = str(found.get("tournament_id", ""))
	var m: Dictionary = found.my_match
	var rounds: Array = found.get("rounds", [])
	_my_box.add_child(UIKit.label("YOUR MATCH • %s" % str(found.get("name", "Cup")).to_upper(), 13, Palette.GOLD_TOP))
	var opponent := str(m.get("opponent_name")) if m.get("opponent_name") != null else "the winner of the other match"
	_my_box.add_child(UIKit.title("%s: you vs %s" % [round_name(int(m.get("round", 0)), maxi(1, rounds.size())), opponent], 21))
	match str(m.get("status", "")):
		"CHECKIN":
			_my_deadline = _unix(str(m.get("checkin_deadline", "")))
			if bool(m.get("ready", false)):
				_my_box.add_child(UIKit.label("You're ready. Waiting for %s to tap READY." % opponent, 16, Color("38d39f"), HORIZONTAL_ALIGNMENT_LEFT, true))
			else:
				_my_box.add_child(UIKit.label("Your match is open!%s" % ((" %s is ready." % opponent) if bool(m.get("opponent_ready", false)) else ""), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
				_ready_button = UIKit.button("READY", UIKit.ButtonKind.PRIMARY, 60)
				_ready_button.pressed.connect(_press_ready.bind(_my_cup_id))
				_my_box.add_child(_ready_button)
			_countdown = UIKit.label("", 16, Palette.ACCENT, HORIZONTAL_ALIGNMENT_LEFT, true)
			_my_box.add_child(_countdown)
		"PLAYING":
			_my_box.add_child(UIKit.label("Your match is being played now.", 16, Palette.TEXT))
		_:
			var opens: Variant = m.get("opens_at")
			var when := "as soon as both players are known" if opens == null else "at %s" % _local_time(str(opens))
			_my_box.add_child(UIKit.label("Your match opens %s. Be here then: you'll have 5 minutes to tap READY, or you lose by walkover." % when, 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))


func _press_ready(cup_id: String) -> void:
	if _ready_button != null:
		_ready_button.disabled = true
	OnlineService.tournament_ready(cup_id)
	_status.text = "You're ready! The match starts when your opponent is ready too."


# --- Live matches -------------------------------------------------------------

func _render_live(items: Array) -> void:
	for child in _live_box.get_children():
		child.queue_free()
	if items.is_empty():
		_live_box.add_child(UIKit.label("No cup matches are being played right now.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		return
	for item in items:
		if not item is Dictionary:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var names: Array[String] = []
		for n in item.get("players", []):
			names.append(str(n))
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.add_child(UIKit.label("  vs  ".join(names), 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		var viewers := int(item.get("viewers", 0))
		var where := "%s • %s" % [str(item.get("tournament_name", "Cup")), round_name(int(item.get("round", 0)), maxi(1, int(item.get("rounds", 1))))]
		if viewers > 0:
			where += "  •  %d watching" % viewers
		texts.add_child(UIKit.label(where, 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		row.add_child(texts)
		row.add_child(_watch_button(str(item.get("room_id", ""))))
		_live_box.add_child(row)


func _watch_button(room_id: String) -> Button:
	var watch := UIKit.button("WATCH", UIKit.ButtonKind.PRIMARY, 50)
	watch.custom_minimum_size.x = 120
	watch.pressed.connect(func() -> void:
		_status.text = "Opening the match..."
		OnlineService.watch_match(room_id))
	return watch


# --- Cups ---------------------------------------------------------------------

func _render_list(items: Array) -> void:
	for child in _list_box.get_children():
		child.queue_free()
	_summaries.clear()
	if items.is_empty():
		_list_box.add_child(UIKit.label("No cups to show yet." if OnlineService.is_connected_to_server() else "Connect to load cups.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		return
	for t in items:
		if t is Dictionary:
			_summaries[str(t.get("tournament_id", ""))] = t
			_list_box.add_child(_tournament_card(t))


## "Prizes in coins: winner 500, runner-up 200" from the coins the admin set, or "".
static func prizes_text(prizes: Variant) -> String:
	if not prizes is Dictionary:
		return ""
	var parts: Array[String] = []
	if int(prizes.get("champion", 0)) > 0:
		parts.append("winner %d" % int(prizes.champion))
	if int(prizes.get("runner_up", 0)) > 0:
		parts.append("runner-up %d" % int(prizes.runner_up))
	if int(prizes.get("semi_finalist", 0)) > 0:
		parts.append("each semi-finalist %d" % int(prizes.semi_finalist))
	if parts.is_empty():
		return ""
	return "Prizes in coins: %s" % ", ".join(parts)


func _tournament_card(t: Dictionary) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var status := str(t.get("status", ""))
	box.add_child(UIKit.title(str(t.get("name", "Tournament")), 20, Color("ffe17a") if status == "REGISTRATION" else Palette.TEXT))
	var info := "%s  •  %d/%d players" % [STATUS_TEXT.get(status, status), int(t.get("entrant_count", 0)), int(t.get("capacity", 0))]
	if t.get("first_round_at") != null:
		info += "  •  first round %s" % _local_time(str(t.first_round_at))
	elif t.get("starts_at") != null:
		info += "  •  starts %s" % _local_time(str(t.starts_at))
	elif status == "REGISTRATION":
		info += "  •  starts when full"
	box.add_child(UIKit.label(info, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	var prizes := prizes_text(t.get("prize_coins"))
	if not prizes.is_empty():
		box.add_child(UIKit.label(prizes, 15, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_LEFT, true))
	if t.get("champion_name") != null:
		box.add_child(UIKit.label("Champion: %s" % str(t.champion_name), 16, Palette.ACCENT))
	var request := str(t.get("request_status")) if t.get("request_status") != null else ""
	var registered := bool(t.get("registered", false))
	if registered:
		box.add_child(UIKit.label(REQUEST_TEXT["approved"], 15, Color("38d39f")))
	elif REQUEST_TEXT.has(request):
		box.add_child(UIKit.label(REQUEST_TEXT[request], 15, Palette.TEXT_MUTED if request == "pending" else Color("ff8a8a")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var tournament_id := str(t.get("tournament_id", ""))
	var needs_approval := bool(t.get("needs_approval", false))
	var waiting := request == "pending"
	if status == "REGISTRATION" and request != "declined":
		var join := UIKit.button(join_button_text(needs_approval, registered, waiting), UIKit.ButtonKind.SECONDARY if registered or waiting else UIKit.ButtonKind.PRIMARY, 50)
		join.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		join.pressed.connect(_toggle_registration.bind(tournament_id, registered or waiting))
		row.add_child(join)
	var view := UIKit.button("BRACKET", UIKit.ButtonKind.GHOST, 50)
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.pressed.connect(func() -> void:
		_selected_id = tournament_id
		OnlineService.tournament_detail(tournament_id))
	row.add_child(view)
	box.add_child(row)
	if needs_approval and (registered or waiting or request == "declined"):
		var chat := UIKit.button(message_button_text(int(t.get("unread_messages", 0))), UIKit.ButtonKind.SECONDARY, 48)
		var title := "Messages with the admin • %s" % str(t.get("name", "Cup"))
		chat.pressed.connect(func() -> void: messages.open(tournament_id, title))
		box.add_child(chat)
	card.add_child(box)
	return card


static func join_button_text(needs_approval: bool, registered: bool, waiting: bool) -> String:
	if registered:
		return "LEAVE"
	if waiting:
		return "CANCEL REQUEST"
	return "ASK TO JOIN" if needs_approval else "JOIN"


## "MESSAGE ADMIN", with the number of unread messages.
static func message_button_text(unread: int) -> String:
	return ("MESSAGE ADMIN (%d new)" % unread) if unread > 0 else "MESSAGE ADMIN"


func _toggle_registration(tournament_id: String, leaving: bool) -> void:
	if not OnlineService.is_connected_to_server():
		_status.text = "Not connected to the online server."
		return
	if not leaving and not OnlineService.is_signed_in():
		_status.text = "Sign in or create an account to join cups."
		SceneRouter.goto("account")
		return
	_selected_id = tournament_id
	if leaving:
		OnlineService.tournament_withdraw(tournament_id)
	else:
		OnlineService.tournament_register(tournament_id)
		var summary: Dictionary = _summaries.get(tournament_id, {})
		_status.text = "Request sent. The admin will answer here." if bool(summary.get("needs_approval", false)) else "You're in! Come back at your match time."
	OnlineService.list_tournaments()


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
	var prizes := prizes_text(t.get("prize_coins"))
	if not prizes.is_empty():
		_detail_box.add_child(UIKit.label(prizes, 15, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_LEFT, true))
	var rounds: Array = t.get("rounds", []) if t.get("rounds") is Array else []
	var times: Array = t.get("round_times", []) if t.get("round_times") is Array else []
	if rounds.is_empty():
		var names: Array[String] = []
		for e in t.get("entrants", []):
			names.append(str(e.get("display_name", "?")))
		_detail_box.add_child(UIKit.label("Players: " + (", ".join(names) if not names.is_empty() else "none yet"), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		for i in times.size():
			_detail_box.add_child(UIKit.label("%s: %s" % [round_name(i, times.size()), _local_time(str(times[i]))], 15, Palette.TEXT_MUTED))
		return
	for i in rounds.size():
		_detail_box.add_child(UIKit.label(round_name(i, rounds.size()).to_upper(), 13, Palette.TEXT_MUTED))
		for m in rounds[i]:
			if not m is Dictionary:
				continue
			var line := UIKit.label(match_line(m), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
			if str(m.get("status", "")) == "PLAYING" and m.get("room_id") != null:
				var row := HBoxContainer.new()
				row.add_theme_constant_override("separation", 8)
				line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				row.add_child(line)
				row.add_child(_watch_button(str(m.room_id)))
				_detail_box.add_child(row)
			else:
				_detail_box.add_child(line)
	if t.get("champion_name") != null:
		_detail_box.add_child(UIKit.title("Champion: %s" % str(t.champion_name), 20, Palette.ACCENT))
		if t.get("runner_up_name") != null:
			_detail_box.add_child(UIKit.label("Runner-up: %s" % str(t.runner_up_name), 16, Palette.TEXT_MUTED))
	var points: Array = t.get("points", []) if t.get("points") is Array else []
	if not points.is_empty():
		_detail_box.add_child(UIKit.label("POINTS IN THIS CUP", 13, Palette.TEXT_MUTED))
		for p in points:
			if p is Dictionary:
				var prize := int(p.get("prize", 0))
				_detail_box.add_child(UIKit.label("%s  —  %d points%s" % [str(p.get("display_name", "?")), int(p.get("points", 0)), ("  •  +%d coins" % prize) if prize > 0 else ""], 15, Palette.TEXT))


static func match_line(m: Dictionary) -> String:
	var names: Array[String] = []
	for p in m.get("players", []):
		names.append(str(p.get("display_name", "?")) if p is Dictionary else ("bye" if str(m.get("result", "")) == "bye" else "TBD"))
	var line := "  vs  ".join(names)
	match str(m.get("status", "")):
		"COMPLETED":
			var how := str(m.get("result", ""))
			if m.get("winner_name") == null:
				line += "  →  nobody came, both out"
			else:
				line += "  →  %s%s" % [str(m.get("winner_name", "?")), "" if how == "completed" else " (%s)" % RESULT_TEXT.get(how, how)]
		"PLAYING":
			var viewers := int(m.get("viewers", 0))
			line += "  •  playing now"
			if viewers > 0:
				line += " • %d watching" % viewers
		"CHECKIN":
			line += "  •  waiting for READY (%d/2)" % int(m.get("ready_count", 0))
		"PENDING":
			if m.get("opens_at") != null:
				line += "  •  opens %s" % _local_time(str(m.opens_at))
			else:
				line += "  •  starting"
	return line


func _render_points(entries: Array, me: Variant) -> void:
	for child in _points_box.get_children():
		child.queue_free()
	if entries.is_empty():
		_points_box.add_child(UIKit.label("No cup points yet. Win a cup match to get on the table.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		return
	var my_id := str(OnlineService.account.get("account_id", "-"))
	for e in entries:
		if not e is Dictionary:
			continue
		var cups := int(e.get("cups", 0))
		var line := "%d.  %s  —  %d points" % [int(e.get("rank", 0)), str(e.get("display_name", "?")), int(e.get("points", 0))]
		if cups > 0:
			line += "  •  %d cup%s" % [cups, "" if cups == 1 else "s"]
		_points_box.add_child(UIKit.label(line, 16, Palette.ACCENT if str(e.get("player_id", "")) == my_id else Palette.TEXT))
	if me is Dictionary and int(me.get("rank", 0)) > entries.size():
		_points_box.add_child(UIKit.label("You: %d.  %d points" % [int(me.rank), int(me.get("points", 0))], 16, Palette.ACCENT))


static func _unix(iso: String) -> float:
	if iso.is_empty():
		return -1.0
	return float(Time.get_unix_time_from_datetime_string(iso.split(".")[0].replace("Z", "")))


## Formats an ISO UTC time in the device's local time.
static func _local_time(iso: String) -> String:
	var unix := Time.get_unix_time_from_datetime_string(iso.split(".")[0].replace("Z", ""))
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local := Time.get_datetime_dict_from_unix_time(int(unix) + bias)
	return "%02d/%02d %02d:%02d" % [int(local.day), int(local.month), int(local.hour), int(local.minute)]


func handle_back() -> void:
	if messages != null and messages.close():
		return
	SceneRouter.goto("online")
