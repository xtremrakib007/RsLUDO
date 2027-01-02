extends BaseScreen
## Cup admin (only accounts the server names as admins): set up cups with their round
## times and coin prizes, approve or decline join requests, message players, and
## start or cancel cups. The server checks every action; others get "admin only".

const CAPACITIES: Array[int] = [4, 8, 16]
const DEFAULT_PRIZES := {"champion": 500, "runner_up": 200, "semi_finalist": 50}

var _status: Label
var _name: LineEdit
var _capacity := 8
var _capacity_buttons: Dictionary = {}
var _closes: LineEdit
var _rounds_box: VBoxContainer
var _round_edits: Array[LineEdit] = []
var _prize_edits: Dictionary = {}
var _list_box: VBoxContainer
var messages: CupMessages


func build() -> void:
	# Only the game's admin sees this page: it stays in English.
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_header("Admin")
	_status = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	content.add_child(HealthPanel.new())
	content.add_child(ReportsPanel.new())
	content.add_child(LivePanel.new())

	var form_card := UIKit.card(Palette.PANEL, 20, 16)
	var form := VBoxContainer.new()
	form.add_theme_constant_override("separation", 8)
	form_card.add_child(form)
	form.add_child(UIKit.title("New cup", 22))
	form.add_child(UIKit.label("Times are in this phone's time, written like 2027-01-05 20:30. Players ask to join and you approve them below.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	form.add_child(UIKit.label("NAME", 13, Palette.TEXT_MUTED))
	_name = _edit("Friday Night Cup")
	form.add_child(_name)
	form.add_child(UIKit.label("PLAYERS", 13, Palette.TEXT_MUTED))
	var sizes := HBoxContainer.new()
	sizes.add_theme_constant_override("separation", 8)
	for n in CAPACITIES:
		var b := UIKit.button(str(n), UIKit.ButtonKind.SECONDARY, 50)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_set_capacity.bind(n))
		_capacity_buttons[n] = b
		sizes.add_child(b)
	form.add_child(sizes)
	form.add_child(UIKit.label("SIGN-UPS CLOSE", 13, Palette.TEXT_MUTED))
	var start := default_close_unix(int(Time.get_unix_time_from_system()))
	_closes = _edit("2027-01-05 20:00")
	_closes.text = local_text(start)
	form.add_child(_closes)
	form.add_child(UIKit.label("ROUND START TIMES", 13, Palette.TEXT_MUTED))
	_rounds_box = VBoxContainer.new()
	_rounds_box.add_theme_constant_override("separation", 6)
	form.add_child(_rounds_box)
	form.add_child(UIKit.label("PRIZES IN COINS", 13, Palette.TEXT_MUTED))
	var prizes := GridContainer.new()
	prizes.columns = 3
	prizes.add_theme_constant_override("h_separation", 8)
	for key in ["champion", "runner_up", "semi_finalist"]:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(UIKit.label({"champion": "Winner", "runner_up": "Runner-up", "semi_finalist": "Each semi-finalist"}[key], 13, Palette.TEXT_MUTED))
		var e := _edit("0")
		e.text = str(DEFAULT_PRIZES[key])
		e.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
		_prize_edits[key] = e
		col.add_child(e)
		prizes.add_child(col)
	form.add_child(prizes)
	var create := UIKit.button("CREATE CUP", UIKit.ButtonKind.PRIMARY, 60)
	create.pressed.connect(_create)
	form.add_child(create)
	content.add_child(form_card)
	_set_capacity(8)

	content.add_child(UIKit.label("YOUR CUPS", 13, Palette.TEXT_MUTED))
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 10)
	content.add_child(_list_box)

	messages = CupMessages.new()
	add_child(messages)
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(func(connected: bool, detail: String) -> void:
		_status.text = detail
		if connected:
			OnlineService.admin_list_tournaments())
	if OnlineService.is_connected_to_server():
		OnlineService.admin_list_tournaments()
	else:
		OnlineService.ensure_connected()
	if not OnlineService.is_admin():
		_status.text = "Only the game's admin can set up cups. Sign in with the admin's Google account."


func _edit(placeholder: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.custom_minimum_size.y = 54
	edit.select_all_on_focus = true
	return edit


func _set_capacity(n: int) -> void:
	_capacity = n
	for key in _capacity_buttons:
		UIKit.style_button(_capacity_buttons[key], Palette.ACCENT if key == n else Palette.PANEL, Color("1b1f3a") if key == n else Palette.TEXT)
	# One start time per round: 2 rounds for 4 players, 3 for 8, 4 for 16.
	var count := round_count(n)
	var close_unix := local_to_unix(_closes.text)
	if close_unix < 0:
		close_unix = default_close_unix(int(Time.get_unix_time_from_system()))
	var old: Array[String] = []
	for e in _round_edits:
		old.append(e.text)
	for child in _rounds_box.get_children():
		child.queue_free()
	_round_edits.clear()
	for i in count:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var label := UIKit.label(round_label(i, count), 15, Palette.TEXT)
		label.custom_minimum_size.x = 150
		row.add_child(label)
		var e := _edit("2027-01-05 20:30")
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		e.text = old[i] if i < old.size() and old.size() == count else local_text(close_unix + 15 * 60 + i * 30 * 60)
		row.add_child(e)
		_round_edits.append(e)
		_rounds_box.add_child(row)


static func round_count(capacity: int) -> int:
	return int(round(log(float(capacity)) / log(2.0)))


static func round_label(index: int, total: int) -> String:
	var from_end := total - index
	if from_end == 1:
		return "Final"
	if from_end == 2:
		return "Semi-finals"
	if from_end == 3:
		return "Quarter-finals"
	return "Round %d" % (index + 1)


## A sensible closing time: the next full hour, an hour from now.
static func default_close_unix(now_unix: int) -> int:
	return (now_unix / 3600 + 2) * 3600


static func _bias_seconds() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


## "2027-01-05 20:30" in the phone's time for a unix time.
static func local_text(unix: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(unix + _bias_seconds())
	return "%04d-%02d-%02d %02d:%02d" % [int(d.year), int(d.month), int(d.day), int(d.hour), int(d.minute)]


## Unix time for "2027-01-05 20:30" in the phone's time, or -1 when it is not a time.
static func local_to_unix(text: String) -> int:
	var t := text.strip_edges().replace("T", " ")
	var regex := RegEx.create_from_string("^(\\d{4})-(\\d{1,2})-(\\d{1,2}) (\\d{1,2}):(\\d{2})$")
	var m := regex.search(t)
	if m == null:
		return -1
	var month := int(m.get_string(2))
	var day := int(m.get_string(3))
	var hour := int(m.get_string(4))
	var minute := int(m.get_string(5))
	if month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59:
		return -1
	var unix := Time.get_unix_time_from_datetime_dict({"year": int(m.get_string(1)), "month": month, "day": day, "hour": hour, "minute": minute, "second": 0})
	return int(unix) - _bias_seconds()


static func utc_iso(unix: int) -> String:
	return Time.get_datetime_string_from_unix_time(unix) + "Z"


func _create() -> void:
	var cup_name := _name.text.strip_edges()
	if cup_name.is_empty():
		_status.text = "Give the cup a name."
		return
	var closes := local_to_unix(_closes.text)
	if closes < 0:
		_status.text = "Write the sign-up closing time like 2027-01-05 20:00."
		return
	var times: Array = []
	for i in _round_edits.size():
		var at := local_to_unix(_round_edits[i].text)
		if at < 0:
			_status.text = "Write the %s time like 2027-01-05 20:30." % round_label(i, _round_edits.size())
			return
		times.append(utc_iso(at))
	var prizes := {}
	for key in _prize_edits:
		var text := (_prize_edits[key] as LineEdit).text.strip_edges()
		if not text.is_valid_int() or int(text) < 0:
			_status.text = "Prizes are whole numbers of coins."
			return
		prizes[key] = int(text)
	OnlineService.admin_create_tournament(cup_name, _capacity, utc_iso(closes), times, prizes)
	_status.text = "Creating the cup..."


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"ERROR":
			_status.text = OnlineService.error_text(message)
		"ADMIN_TOURNAMENT_CREATED":
			_status.text = "Cup created. Players can ask to join now."
			_name.text = ""
		"ADMIN_TOURNAMENTS":
			_render(message.get("tournaments", []))
		"CUP_MESSAGE":
			OnlineService.admin_list_tournaments()


func _render(items: Array) -> void:
	for child in _list_box.get_children():
		child.queue_free()
	if items.is_empty():
		_list_box.add_child(UIKit.label("No cups yet. Create one above.", 16, Palette.TEXT_MUTED))
		return
	for t in items:
		if t is Dictionary:
			_list_box.add_child(_cup_card(t))


func _cup_card(t: Dictionary) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	var cup_id := str(t.get("tournament_id", ""))
	var cup_name := str(t.get("name", "Cup"))
	var status := str(t.get("status", ""))
	box.add_child(UIKit.title(cup_name, 20))
	var status_names := {"REGISTRATION": "Sign-ups open", "IN_PROGRESS": "In progress", "COMPLETED": "Finished", "CANCELLED": "Cancelled"}
	var info := "%s  •  %d/%d players" % [status_names.get(status, status), int(t.get("entrant_count", 0)), int(t.get("capacity", 0))]
	if t.get("starts_at") != null:
		info += "  •  sign-ups close %s" % local_text(int(Time.get_unix_time_from_datetime_string(str(t.starts_at).split(".")[0].replace("Z", ""))))
	box.add_child(UIKit.label(info, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	var unread := int(t.get("unread_messages", 0))
	if unread > 0:
		box.add_child(UIKit.label("%d new message%s" % [unread, "" if unread == 1 else "s"], 15, Palette.ACCENT))
	var requests: Array = t.get("requests", []) if t.get("requests") is Array else []
	if not requests.is_empty():
		box.add_child(UIKit.label("JOIN REQUESTS", 13, Palette.GOLD_TOP))
	for r in requests:
		if not r is Dictionary:
			continue
		var account_id := str(r.get("account_id", ""))
		var who := str(r.get("display_name", "Player"))
		box.add_child(UIKit.label(request_line(r), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var approve := UIKit.button("APPROVE", UIKit.ButtonKind.PRIMARY, 48)
		approve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		approve.pressed.connect(func() -> void:
			_status.text = "Approving %s..." % who
			OnlineService.admin_approve_request(cup_id, account_id))
		row.add_child(approve)
		var decline := UIKit.button("DECLINE", UIKit.ButtonKind.SECONDARY, 48)
		decline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		decline.pressed.connect(func() -> void:
			_status.text = "Declining %s..." % who
			OnlineService.admin_decline_request(cup_id, account_id))
		row.add_child(decline)
		row.add_child(_message_button(cup_id, cup_name, account_id, who, int(r.get("unread", 0))))
		box.add_child(row)
	var entrants: Array = t.get("entrants", []) if t.get("entrants") is Array else []
	if not entrants.is_empty():
		box.add_child(UIKit.label("PLAYERS", 13, Palette.TEXT_MUTED))
	for e in entrants:
		if not e is Dictionary:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var who := str(e.get("display_name", "Player"))
		var name_label := UIKit.label(who, 16, Palette.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		row.add_child(_message_button(cup_id, cup_name, str(e.get("player_id", "")), who, int(e.get("unread", 0))))
		box.add_child(row)
	if status == "REGISTRATION" or status == "IN_PROGRESS":
		var actions := HBoxContainer.new()
		actions.add_theme_constant_override("separation", 8)
		if status == "REGISTRATION":
			var start := UIKit.button("START NOW", UIKit.ButtonKind.SECONDARY, 48)
			start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			start.pressed.connect(func() -> void: OnlineService.admin_start_tournament(cup_id))
			actions.add_child(start)
		var cancel := UIKit.button("CANCEL CUP", UIKit.ButtonKind.GHOST, 48)
		cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cancel.pressed.connect(_confirm_cancel.bind(cancel, cup_id))
		actions.add_child(cancel)
		box.add_child(actions)
	return card


## Cancelling needs a second tap, so a cup is not cancelled by accident.
func _confirm_cancel(button: Button, cup_id: String) -> void:
	if button.text != "TAP AGAIN TO CANCEL":
		button.text = "TAP AGAIN TO CANCEL"
		return
	OnlineService.admin_cancel_tournament(cup_id)
	_status.text = "Cup cancelled."


func _message_button(cup_id: String, cup_name: String, account_id: String, who: String, unread: int) -> Button:
	var b := UIKit.button(("MESSAGE (%d)" % unread) if unread > 0 else "MESSAGE", UIKit.ButtonKind.GHOST, 48)
	b.custom_minimum_size.x = 140
	b.pressed.connect(func() -> void: messages.open(cup_id, "%s • %s" % [who, cup_name], account_id))
	return b


## "Ann  •  12 wins in 30 games, 1 cup" for a join request.
static func request_line(r: Dictionary) -> String:
	var cups := int(r.get("cups", 0))
	var line := "%s  •  %d wins in %d games" % [str(r.get("display_name", "Player")), int(r.get("wins", 0)), int(r.get("games_played", 0))]
	if cups > 0:
		line += ", %d cup%s" % [cups, "" if cups == 1 else "s"]
	return line


func handle_back() -> void:
	if messages != null and messages.close():
		return
	SceneRouter.goto("tournaments")
