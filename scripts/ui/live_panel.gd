class_name LivePanel
extends VBoxContainer
## Live settings on the Admin screen: change events, prizes and messages for every player
## without an app update. The server checks each change and sends it to everyone.

const FEATURES := [["voice", "Voice chat"], ["chat", "Match chat and reactions"], ["coin_tables", "Coin tables"], ["cups", "Joining cups"], ["snakes_online", "Snakes & Ladders online"], ["six_players", "5 and 6 players online"], ["league", "Weekly league"], ["instant_dice", "Dice rolls at once when tapped"]]
const SAVED := "Saved. Players have it now."

var _status: Label
var _body: VBoxContainer
var _message_title: LineEdit
var _message_text: LineEdit
var _event_week := 0
var _event_title: LineEdit
var _event_goal: OptionButton
var _event_target: LineEdit
var _event_coins: LineEdit
var _daily: Array[LineEdit] = []
var _build: LineEdit


func _ready() -> void:
	name = "LivePanel"
	add_theme_constant_override("separation", 10)
	add_child(UIKit.section_label("LIVE SETTINGS"))
	add_child(UIKit.label("Changes reach players at once, without an app update.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	_status = UIKit.label("", 16, Palette.GOLD_SOFT, HORIZONTAL_ALIGNMENT_LEFT, true)
	_status.name = "LiveStatus"
	add_child(_status)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 12)
	add_child(_body)
	OnlineService.message_received.connect(_on_message)
	rebuild()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"LIVE_SETTINGS":
			if bool(message.get("saved", false)):
				_status.text = SAVED
			# LiveSettings takes the same message; rebuild once it has.
			rebuild.call_deferred()
		"ERROR":
			if str(message.get("request", "")) == "ADMIN_LIVE_SETTINGS":
				_status.text = OnlineService.error_text(message)


func _send(changes: Dictionary) -> void:
	if not OnlineService.is_admin() or not OnlineService.is_connected_to_server():
		_status.text = "Sign in with the admin's Google account first."
		return
	_status.text = "Saving..."
	OnlineService.admin_change_live_settings(changes)


func rebuild() -> void:
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_build_message()
	_build_extra_coins()
	_build_event()
	_build_daily()
	_build_switches()
	_build_match_rooms()
	_build_update()


# --- Parts -------------------------------------------------------------------

func _build_message() -> void:
	var box := _card("Message on Home")
	var now := LiveSettings.message()
	_note(box, "Showing now, %s left." % LiveSettings.time_left(int(now.until)) if not now.is_empty() else "No message is showing.")
	_message_title = _edit(box, "TITLE", "Eid Mubarak!", str(now.get("title", "")), 32)
	_message_text = _edit(box, "TEXT", "Double coins all weekend. Play with your friends!", str(now.get("text", "")), 140)
	var row := _row(box)
	for days in [1, 3, 7]:
		_button(row, "SHOW %d DAY%s" % [days, "" if days == 1 else "S"], UIKit.ButtonKind.PRIMARY, _save_message.bind(days))
	if not now.is_empty():
		_button(box, "REMOVE MESSAGE", UIKit.ButtonKind.GHOST, _send.bind({"message": null}))


func _save_message(days: int) -> void:
	if _message_title.text.strip_edges().is_empty() or _message_text.text.strip_edges().is_empty():
		_status.text = "Write a title and a text for the message."
		return
	_send({"message": {"title": _message_title.text, "text": _message_text.text, "days": days}})


func _build_extra_coins() -> void:
	var box := _card("Extra coins")
	var factor := LiveSettings.coin_factor()
	_note(box, "Every match pays %d times the coins, %s left." % [factor, LiveSettings.time_left(int(LiveSettings.settings.extra_coins.until))] if factor > 1 else "Matches pay the usual coins. Cup prizes and coin tables never change.")
	for n in [2, 3]:
		var row := _row(box)
		for days in [1, 2, 7]:
			_button(row, "x%d, %d DAY%s" % [n, days, "" if days == 1 else "S"], UIKit.ButtonKind.SECONDARY, _send.bind({"extra_coins": {"factor": n, "days": days}}))
	if factor > 1:
		_button(box, "STOP EXTRA COINS", UIKit.ButtonKind.GHOST, _send.bind({"extra_coins": null}))


func _build_event() -> void:
	var box := _card("Weekly challenge")
	var this_week := Rewards.week_of(Rewards.today())
	var row := _row(box)
	for i in 2:
		_button(row, ["THIS WEEK", "NEXT WEEK"][i], UIKit.ButtonKind.PRIMARY if i == _event_week else UIKit.ButtonKind.SECONDARY, func() -> void:
			_event_week = i
			rebuild.call_deferred())
	var week := this_week + _event_week
	var event := Rewards.event_for_week(week)
	_note(box, "Now: %s, %s, %d coins." % [event.title, event.text, event.coins])
	_event_title = _edit(box, "TITLE", "Win Week", str(event.title), 32)
	box.add_child(UIKit.label("GOAL", 13, Palette.TEXT_MUTED))
	_event_goal = OptionButton.new()
	_event_goal.custom_minimum_size.y = 54
	for stat in Rewards.EVENT_GOALS:
		_event_goal.add_item(str(Rewards.EVENT_GOALS[stat][1]) % "...")
		_event_goal.set_item_metadata(-1, stat)
		if stat == event.stat:
			_event_goal.select(_event_goal.item_count - 1)
	box.add_child(_event_goal)
	var numbers := _row(box)
	_event_target = _number(numbers, "HOW MANY", int(event.target))
	_event_coins = _number(numbers, "COINS", int(event.coins))
	_button(box, "SAVE CHALLENGE", UIKit.ButtonKind.PRIMARY, _save_event.bind(week))
	if Rewards.live_events.has(week):
		_button(box, "USE THE NORMAL CHALLENGE", UIKit.ButtonKind.GHOST, _send.bind({"event": {"week": week, "event": null}}))


func _save_event(week: int) -> void:
	var target := _read(_event_target, 1, 50)
	var coins := _read(_event_coins, 1, 5000)
	if _event_title.text.strip_edges().is_empty() or target < 0 or coins < 0:
		_status.text = "Write a title, how many (1 to 50) and the coins (1 to 5000)."
		return
	_send({"event": {"week": week, "event": {"title": _event_title.text, "stat": str(_event_goal.get_selected_metadata()), "target": target, "coins": coins}}})


func _build_daily() -> void:
	var box := _card("Daily bonus and missions")
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	box.add_child(grid)
	_daily.clear()
	for i in 7:
		_daily.append(_number(grid, "DAY %d" % (i + 1), int(Rewards.daily_table[i])))
	_button(box, "SAVE DAILY BONUS", UIKit.ButtonKind.PRIMARY, _save_daily)
	if Rewards.daily_table != Rewards.DAILY_COINS:
		_button(box, "USE THE NORMAL AMOUNTS", UIKit.ButtonKind.GHOST, _send.bind({"daily": null}))
	box.add_child(UIKit.label("MISSION COINS", 13, Palette.TEXT_MUTED))
	var row := _row(box)
	for n in [1, 2, 3]:
		_button(row, "NORMAL" if n == 1 else "x%d" % n, UIKit.ButtonKind.PRIMARY if n == Missions.factor else UIKit.ButtonKind.SECONDARY, _send.bind({"mission_factor": n}))


func _save_daily() -> void:
	var amounts: Array = []
	for edit in _daily:
		amounts.append(_read(edit, 1, 2000))
	if amounts.min() < 0:
		_status.text = "Daily bonuses are whole numbers from 1 to 2000."
		return
	_send({"daily": amounts})


func _build_switches() -> void:
	var box := _card("Switch a feature off")
	_note(box, "For when something is broken. Matches being played go on.")
	for feature in FEATURES:
		var on := not LiveSettings.is_off(feature[0])
		var off: Array = LiveSettings.settings.off.duplicate()
		if on:
			off.append(feature[0])
		else:
			off.erase(feature[0])
		var row := _row(box)
		var label := UIKit.label(feature[1], 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var b := UIKit.button("ON" if on else "OFF", UIKit.ButtonKind.SECONDARY if on else UIKit.ButtonKind.GHOST, 46)
		b.name = "Switch_" + str(feature[0])
		b.custom_minimum_size.x = 110
		b.pressed.connect(_send.bind({"off": off}))
		row.add_child(b)


## How many of the new matches run apart from the main server (docs/MATCH_ROOMS.md).
func _build_match_rooms() -> void:
	var box := _card("Separate matches")
	_note(box, "How many new online matches run apart from the main server, so a busy or restarting server does not stop them. Start small. Matches being played stay where they are.")
	var row := _row(box)
	for share in [0, 5, 25, 100]:
		var on: bool = int(LiveSettings.settings.match_rooms) == share
		var b := _button(row, "OFF" if share == 0 else "%d%%" % share, UIKit.ButtonKind.PRIMARY if on else UIKit.ButtonKind.SECONDARY, _send.bind({"match_rooms": share}))
		b.name = "MatchRooms_%d" % share


func _build_update() -> void:
	var box := _card("Ask players to update")
	_note(box, "The build number of the app that is out on Google Play, such as 1510. Players with an older one are asked to update. 0 asks nobody.")
	_build = _number(box, "NEWEST BUILD", int(LiveSettings.settings.newest_build))
	_button(box, "SAVE BUILD", UIKit.ButtonKind.PRIMARY, func() -> void:
		var number := _read(_build, 0, 10000000)
		if number < 0:
			_status.text = "The build is a whole number, such as 1510."
			return
		_send({"newest_build": number}))


# --- Helpers -----------------------------------------------------------------

func _card(title: String) -> VBoxContainer:
	var card := UIKit.card(Palette.PANEL, 20, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	box.add_child(UIKit.title(title, 22))
	_body.add_child(card)
	return box


func _note(box: Control, text: String) -> void:
	box.add_child(UIKit.label(text, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))


func _row(box: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	return row


func _button(box: Control, text: String, kind: int, action: Callable) -> Button:
	var b := UIKit.button(text, kind, 50)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 17)
	b.pressed.connect(action)
	box.add_child(b)
	return b


func _edit(box: Control, caption: String, placeholder: String, value: String, limit: int) -> LineEdit:
	box.add_child(UIKit.label(caption, 13, Palette.TEXT_MUTED))
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.text = value
	edit.max_length = limit
	edit.custom_minimum_size.y = 54
	box.add_child(edit)
	return edit


func _number(box: Control, caption: String, value: int) -> LineEdit:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(column)
	var edit := _edit(column, caption, "0", str(value), 8)
	edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	edit.select_all_on_focus = true
	return edit


## The whole number in a field, or -1 when it is not one between low and high.
static func _read(edit: LineEdit, low: int, high: int) -> int:
	var text := edit.text.strip_edges()
	return int(text) if text.is_valid_int() and int(text) >= low and int(text) <= high else -1
