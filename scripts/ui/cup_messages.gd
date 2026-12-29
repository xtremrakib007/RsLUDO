class_name CupMessages
extends Control
## Messages between the cup admin and one player about a cup, shown over the screen.
##
## A player opens it from their cup card ("MESSAGE ADMIN"); the admin opens it for a
## player from the Admin screen. Messages go through the game server, which cleans the
## text like match chat (no links, blocked words starred) and keeps them with the cup.

const MAX_TEXT := 120

var tournament_id := ""
## The player's account id when the admin writes to them; empty for the player.
var account_id := ""
var _log: VBoxContainer
var _input: LineEdit
var _title: Label
var _scroll: ScrollContainer


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			close())
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := UIKit.card(Palette.BG_TOP, 26, 18)
	panel.custom_minimum_size = Vector2(560, 620)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	_title = UIKit.title("Messages", 24)
	box.add_child(_title)
	box.add_child(UIKit.label("Only you and the cup admin see these messages.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(_scroll)
	_log = VBoxContainer.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.add_theme_constant_override("separation", 8)
	_scroll.add_child(_log)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_input = LineEdit.new()
	_input.placeholder_text = "Write a message"
	_input.max_length = MAX_TEXT
	_input.custom_minimum_size.y = 54
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.text_submitted.connect(func(_text: String) -> void: _submit())
	row.add_child(_input)
	var send := UIKit.button("SEND", UIKit.ButtonKind.PRIMARY, 54)
	send.custom_minimum_size.x = 110
	send.pressed.connect(_submit)
	row.add_child(send)
	box.add_child(row)
	var close_button := UIKit.button("CLOSE", UIKit.ButtonKind.GHOST, 50)
	close_button.pressed.connect(close)
	box.add_child(close_button)


func _ready() -> void:
	OnlineService.message_received.connect(_on_message)


## Opens the conversation about a cup. `player_account_id` is set only by the admin.
func open(cup_id: String, title_text: String, player_account_id: String = "") -> void:
	tournament_id = cup_id
	account_id = player_account_id
	_title.text = title_text
	_show([])
	visible = true
	OnlineService.request_cup_messages(cup_id, player_account_id)


func close() -> bool:
	if not visible:
		return false
	visible = false
	return true


func _submit() -> void:
	var text := _input.text.strip_edges()
	if text.is_empty() or tournament_id.is_empty():
		return
	OnlineService.send_cup_message(tournament_id, text, account_id)
	_input.text = ""


func _on_message(message: Dictionary) -> void:
	if not visible:
		return
	match str(message.get("type", "")):
		"CUP_MESSAGES":
			if str(message.get("tournament_id", "")) == tournament_id:
				_show(message.get("messages", []))
		"CUP_MESSAGE":
			var m: Dictionary = message.get("message", {}) if message.get("message") is Dictionary else {}
			var thread_owner := str(m.get("account_id", ""))
			if str(message.get("tournament_id", "")) == tournament_id and (account_id.is_empty() or thread_owner == account_id):
				_add_line(m)
				# Seen while open: mark it read on the server.
				OnlineService.request_cup_messages(tournament_id, account_id)


func _show(messages: Array) -> void:
	for child in _log.get_children():
		child.queue_free()
	if messages.is_empty():
		_log.add_child(UIKit.label("No messages yet.", 16, Palette.TEXT_MUTED))
	for m in messages:
		if m is Dictionary:
			_add_line(m)


func _add_line(m: Dictionary) -> void:
	var line := UIKit.label(line_text(m, not account_id.is_empty()), 17, Palette.ACCENT if str(m.get("from", "")) == "admin" else Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_log.add_child(line)
	await get_tree().process_frame
	if is_inside_tree():
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)


## "You: hi" for your own messages; the other side's name otherwise.
static func line_text(m: Dictionary, viewer_is_admin: bool) -> String:
	var from := str(m.get("from", ""))
	var mine := (from == "admin") == viewer_is_admin
	var who := "You" if mine else ("Admin" if from == "admin" else str(m.get("display_name", "Player")))
	return "%s: %s" % [who, str(m.get("text", ""))]
