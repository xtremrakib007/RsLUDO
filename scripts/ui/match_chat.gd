class_name MatchChat
extends Control
## Chat, quick emoji reactions and voice chat for an online match.
##
## The game screen puts make_button_row() next to its turn hint and adds this
## overlay on top of the board. Messages, reactions and voice all go through the
## game server to the other players in the same room (server/src/chat.js).
## Players can mute anyone: that hides their messages and reactions and silences
## their voice on this device. Tapping a player's name offers friends, block and report.

const MAX_TEXT := 120
const MAX_LOG := 60
const BUBBLE_SECONDS := 3.0
## Requests this overlay sends; the server's errors for them are handled here, not by the board.
const REQUESTS: Array[String] = ["CHAT_SEND", "EMOTE", "CHAT_HISTORY", "VOICE_STATE", "VOICE_DATA"]
const PHRASES: Array[String] = ["Good luck!", "Nice move!", "Haha!", "Oops!", "Hurry up!", "Well played!", "Thanks!", "Good game!"]

enum Glyph { CHAT, MIC, MIC_OFF, SPEAKER, SPEAKER_OFF }

## Returns the Control that stands for a seat (its name card), for placing bubbles.
var anchor_for_seat: Callable
var voice: VoiceChat
var panel_open := false
var unread := 0
## False when the server is older and has no chat: the buttons are hidden.
var available := true
## Voices of other players are heard from the start, like text chat. Remembers for
## this launch when the player turned them off.
static var hear_voices := true
var _button_row: HBoxContainer
## The first CHAT_HISTORY also tells whether the server has chat: an older server
## gives no answer (or UNKNOWN_COMMAND) and the chat hides itself.
var _probe_pending := false
var _probe_deadline_ms := -1
var _confirmed := false
const PROBE_WAIT_MS := 6000

var _chat_button: Button
var _mic_button: Button
var _speaker_button: Button
var _badge: Label
var _backdrop: ColorRect
var _panel: PanelContainer
var _log: VBoxContainer
var _log_scroll: ScrollContainer
var _input: LineEdit
var _players_box: VBoxContainer
## player id -> whether their microphone is on, for players with voice on (from the server).
var _voice_on: Dictionary = {}
var _talking_badges: Dictionary = {}
var _seen_ids: Dictionary = {}


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	voice = VoiceChat.new()
	voice.name = "Voice"
	voice.send_request = _send
	# Muted players stay muted when the board is opened again.
	for id in OnlineService.muted_players:
		voice.set_muted(id, true)
	add_child(voice)


func _ready() -> void:
	_build_panel()
	voice.state_changed.connect(func(_l: bool, _m: bool) -> void: _refresh_buttons())
	LiveSettings.changed.connect(_on_live_settings)
	voice.mic_unavailable.connect(_on_mic_unavailable)
	voice.speaking_changed.connect(_on_speaking_changed)
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.friends_changed.connect(_refresh_players)
	_request_history()
	_refresh_buttons()


func _exit_tree() -> void:
	# Leaving the board turns voice off for the others too.
	if (voice.listening or voice.mic) and not OnlineService.room_snapshot.is_empty():
		_send({"type": "VOICE_STATE", "listening": false, "mic": false})


func _request_history() -> void:
	if not available or not OnlineService.is_connected_to_server():
		return
	if not _confirmed:
		_probe_pending = true
		_probe_deadline_ms = Time.get_ticks_msec() + PROBE_WAIT_MS
	_send({"type": "CHAT_HISTORY"})


## After a reconnect: catch up on messages and tell the server our voice settings again.
func _on_connection_changed(connected: bool, _detail: String) -> void:
	if not connected:
		_probe_deadline_ms = -1
		return
	_request_history()
	if available and (voice.listening or voice.mic):
		_send({"type": "VOICE_STATE", "listening": voice.listening, "mic": voice.mic})


func _send(message: Dictionary) -> void:
	if available and OnlineService.is_connected_to_server():
		OnlineService.send_request(message)


# --- Buttons next to the turn hint -------------------------------------------

func make_button_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_button_row = row
	_chat_button = _round_button(Glyph.CHAT, "Chat and reactions")
	_chat_button.pressed.connect(toggle_panel)
	_badge = UIKit.label("", 13, Palette.TEXT_DARK, HORIZONTAL_ALIGNMENT_CENTER)
	_badge.add_theme_stylebox_override("normal", UIKit.flat_style(Palette.ACCENT, 10, Color(0, 0, 0, 0), 0, 2))
	_badge.position = Vector2(34, -4)
	_badge.custom_minimum_size = Vector2(22, 20)
	_badge.visible = false
	_chat_button.add_child(_badge)
	_mic_button = _round_button(Glyph.MIC_OFF, "Microphone")
	_mic_button.pressed.connect(func() -> void:
		voice.set_mic(not voice.mic)
		hear_voices = voice.listening)
	_speaker_button = _round_button(Glyph.SPEAKER_OFF, "Hear voice chat")
	_speaker_button.pressed.connect(func() -> void: _toggle_listening())
	row.add_child(_chat_button)
	row.add_child(_speaker_button)
	row.add_child(_mic_button)
	_on_live_settings()
	return row


func _round_button(kind: int, tip: String) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(54, 54)
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	UIKit.style_button(b, Palette.PANEL_STRONG, Palette.TEXT, 1, 27)
	var icon := _GlyphIcon.new(kind)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.name = "Icon"
	b.add_child(icon)
	UIKit.add_press_feedback(b)
	return b


## The admin switched voice chat off or on for everyone (LiveSettings).
func _on_live_settings() -> void:
	var off := LiveSettings.is_off("voice")
	if off and (voice.listening or voice.mic):
		voice.set_mic(false)
		voice.set_listening(false)
	if _mic_button != null:
		_mic_button.visible = not off
		_speaker_button.visible = not off


func _toggle_listening() -> void:
	hear_voices = not voice.listening
	voice.set_listening(hear_voices)


func _refresh_buttons() -> void:
	if _mic_button == null:
		return
	_set_glyph(_mic_button, Glyph.MIC if voice.mic else Glyph.MIC_OFF, voice.mic)
	_set_glyph(_speaker_button, Glyph.SPEAKER if voice.listening else Glyph.SPEAKER_OFF, voice.listening)
	_mic_button.tooltip_text = "Microphone on: tap to stop talking" if voice.mic else "Turn on the microphone to talk"
	_speaker_button.tooltip_text = "Voice chat on: tap to turn off" if voice.listening else "Turn on voice chat to hear players"
	_badge.text = str(mini(unread, 99))
	_badge.visible = unread > 0 and not panel_open


func _set_glyph(b: Button, kind: int, active: bool) -> void:
	var icon := b.get_node("Icon") as _GlyphIcon
	icon.kind = kind
	icon.queue_redraw()
	UIKit.style_button(b, Color("2fb457") if active else Palette.PANEL_STRONG, Palette.TEXT, 1, 27)


func _on_mic_unavailable(reason: String) -> void:
	_refresh_buttons()
	_toast(reason)


func _toast(text: String) -> void:
	var screen := get_parent()
	if screen != null and screen.has_method("show_toast"):
		screen.show_toast(text)


# --- Chat panel ------------------------------------------------------------

func toggle_panel() -> void:
	if panel_open:
		close_panel()
	else:
		open_panel()


func open_panel() -> void:
	panel_open = true
	unread = 0
	_backdrop.visible = true
	_panel.visible = true
	_refresh_players()
	_refresh_buttons()
	_scroll_to_end()


## Closes the panel; returns false when it was already closed (for the back button).
func close_panel() -> bool:
	if not panel_open:
		return false
	panel_open = false
	_backdrop.visible = false
	_panel.visible = false
	_input.release_focus()
	DisplayServer.virtual_keyboard_hide()
	_refresh_buttons()
	return true


func _build_panel() -> void:
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0, 0, 0, 0.35)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.visible = false
	_backdrop.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			close_panel())
	add_child(_backdrop)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIKit.flat_style(Color("111c37"), 26, Palette.PANEL_BORDER, 2, 16))
	_panel.anchor_left = 0.03
	_panel.anchor_right = 0.97
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_bottom = -12.0
	_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_panel.visible = false
	add_child(_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)

	var top := HBoxContainer.new()
	var title := UIKit.title("Chat", 26)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var close := UIKit.button("Close", UIKit.ButtonKind.SECONDARY, 48)
	close.custom_minimum_size.x = 110
	close.pressed.connect(close_panel)
	top.add_child(close)
	box.add_child(top)

	_log_scroll = ScrollContainer.new()
	_log_scroll.custom_minimum_size = Vector2(0, 240)
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log = VBoxContainer.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.add_theme_constant_override("separation", 6)
	_log_scroll.add_child(_log)
	box.add_child(_log_scroll)
	_add_log_note("Say hello! Be kind: messages go to everyone in this match.")

	var emotes := HFlowContainer.new()
	emotes.add_theme_constant_override("h_separation", 6)
	emotes.add_theme_constant_override("v_separation", 6)
	for id in EmoteIcon.IDS:
		var b := Button.new()
		b.custom_minimum_size = Vector2(56, 56)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = EmoteIcon.NAMES[id]
		UIKit.style_button(b, Palette.PANEL, Palette.TEXT, 1, 16)
		var icon := EmoteIcon.new(id, 40)
		icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		icon.offset_left = 8
		icon.offset_top = 8
		icon.offset_right = -8
		icon.offset_bottom = -8
		b.add_child(icon)
		b.pressed.connect(send_emote.bind(id))
		emotes.add_child(b)
	box.add_child(emotes)

	var phrases := HFlowContainer.new()
	phrases.add_theme_constant_override("h_separation", 6)
	phrases.add_theme_constant_override("v_separation", 6)
	for phrase in PHRASES:
		var p := Button.new()
		p.text = phrase
		p.focus_mode = Control.FOCUS_NONE
		p.custom_minimum_size = Vector2(0, 44)
		UIKit.style_button(p, Palette.PANEL_STRONG, Palette.TEXT, 1, 20)
		p.add_theme_font_size_override("font_size", 17)
		p.pressed.connect(send_text.bind(phrase))
		phrases.add_child(p)
	box.add_child(phrases)

	var input_row := HBoxContainer.new()
	input_row.add_theme_constant_override("separation", 8)
	_input = LineEdit.new()
	_input.placeholder_text = "Type a message"
	_input.max_length = MAX_TEXT
	_input.custom_minimum_size = Vector2(0, 52)
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.add_theme_font_size_override("font_size", 19)
	_input.add_theme_stylebox_override("normal", UIKit.flat_style(Palette.FIELD, 16, Palette.PANEL_BORDER, 1, 12))
	_input.add_theme_stylebox_override("focus", UIKit.flat_style(Palette.FIELD, 16, Palette.ACCENT, 2, 12))
	_input.text_submitted.connect(func(_t: String) -> void: _submit())
	input_row.add_child(_input)
	var send := UIKit.button("Send", UIKit.ButtonKind.PRIMARY, 52)
	send.custom_minimum_size.x = 100
	send.pressed.connect(_submit)
	input_row.add_child(send)
	box.add_child(input_row)

	box.add_child(UIKit.label("Players (tap a name to add, block or report)", 15, Palette.TEXT_MUTED))
	_players_box = VBoxContainer.new()
	_players_box.add_theme_constant_override("separation", 4)
	box.add_child(_players_box)


func _process(_delta: float) -> void:
	if _probe_deadline_ms >= 0 and Time.get_ticks_msec() > _probe_deadline_ms:
		_probe_deadline_ms = -1
		_probe_pending = false
		_set_unavailable()
	if _panel == null or not _panel.visible:
		return
	# Keep the typing row above the phone's on-screen keyboard.
	var keyboard := DisplayServer.virtual_keyboard_get_height()
	var lift := 12.0
	if keyboard > 0 and _input.has_focus():
		var window_h := float(DisplayServer.window_get_size().y)
		if window_h > 0.0:
			lift = keyboard * get_viewport_rect().size.y / window_h + 8.0
	_panel.offset_bottom = -lift
	_panel.offset_top = minf(_panel.offset_top, _panel.offset_bottom)


func _submit() -> void:
	var text := _input.text.strip_edges()
	if text.is_empty():
		return
	send_text(text)
	_input.text = ""


func send_text(text: String) -> void:
	var clean := text.strip_edges().substr(0, MAX_TEXT)
	if clean.is_empty():
		return
	_send({"type": "CHAT_SEND", "text": clean})


func send_emote(id: String) -> void:
	if not id in EmoteIcon.IDS:
		return
	_send({"type": "EMOTE", "emote": id})
	close_panel()


# --- Server messages -------------------------------------------------------

## True for an ERROR that belongs to chat (the board then ignores it).
func handles_error(message: Dictionary) -> bool:
	var reason := str(message.get("reason", ""))
	var request := str(message.get("request", ""))
	if reason == "UNKNOWN_COMMAND" and _probe_pending:
		_probe_pending = false
		_set_unavailable()
		return true
	if request in BaseScreen.FRIEND_REQUESTS:
		return true # The screen shows it as a short note.
	if not request in REQUESTS:
		return false
	if reason == "FEATURE_OFF":
		if request == "VOICE_STATE":
			voice.set_mic(false)
			voice.set_listening(false)
		_toast(OnlineService.error_text(message))
		return true
	if reason == "CHAT_MUTED":
		voice.set_mic(false)
		_toast(OnlineService.error_text(message))
		return true
	if request != "VOICE_DATA" and reason in ["CHAT_TOO_FAST", "RATE_LIMITED"]:
		_toast(OnlineService.error_text(message))
	return true


## The server has no chat yet: hide the buttons and send nothing more.
func _set_unavailable() -> void:
	available = false
	voice.set_mic(false)
	voice.set_listening(false)
	close_panel()
	if _button_row != null:
		_button_row.visible = false


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"CHAT":
			if message.get("message") is Dictionary:
				_add_chat(message.message, true)
		"CHAT_HISTORY":
			_probe_pending = false
			_probe_deadline_ms = -1
			var limits: Variant = message.get("voice")
			voice.set_server_piece_ms(int(limits.get("piece_ms", 0)) if limits is Dictionary else 0)
			if not LiveSettings.is_off("voice") and not _confirmed and hear_voices:
				voice.set_listening(true)
			_confirmed = true
			for item in message.get("messages", []):
				if item is Dictionary:
					_add_chat(item, false)
		"EMOTE":
			var from := str(message.get("player_id", ""))
			if voice.muted.has(from):
				return
			show_emote(int(message.get("seat", -1)), str(message.get("emote", "")))
		"VOICE_STATE":
			_voice_on.clear()
			for item in message.get("players", []):
				if item is Dictionary:
					_voice_on[str(item.get("player_id", ""))] = bool(item.get("mic", false))
			for id in voice.speaker_ids():
				if not _voice_on.has(id):
					voice.forget_speaker(id)
			_refresh_players()
		"VOICE_DATA":
			voice.receive(message)
		"CHAT_MUTED":
			voice.set_mic(false)
		"ROOM_SNAPSHOT", "RESYNC":
			if panel_open:
				_refresh_players()


func _add_chat(item: Dictionary, live: bool) -> void:
	var id := str(item.get("id", ""))
	if not id.is_empty():
		if _seen_ids.has(id):
			return
		_seen_ids[id] = true
	var from := str(item.get("player_id", ""))
	if voice.muted.has(from):
		return
	var seat := int(item.get("seat", -1))
	var mine := from == OnlineService.player_id
	var name := "You" if mine else str(item.get("display_name", "Player"))
	var text := str(item.get("text", ""))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	if seat >= 0 and seat < Palette.SEAT_COLORS.size():
		var dot := UIKit.color_dot(Palette.seat_color(seat), 14)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(dot)
	var label := UIKit.label("%s: %s" % [Language.say(name) if mine else name, _readable(text)], 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(label)
	_log.add_child(line)
	while _log.get_child_count() > MAX_LOG:
		_log.get_child(0).free()
	if live:
		if not mine:
			show_text_bubble(seat, text)
			if not panel_open:
				unread += 1
				_refresh_buttons()
		_scroll_to_end()


func _add_log_note(text: String) -> void:
	_log.add_child(UIKit.label(text, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))


func _scroll_to_end() -> void:
	if _log_scroll == null:
		return
	await get_tree().process_frame
	if is_instance_valid(_log_scroll):
		_log_scroll.scroll_vertical = int(_log_scroll.get_v_scroll_bar().max_value)


func _refresh_players() -> void:
	if _players_box == null:
		return
	for child in _players_box.get_children():
		child.queue_free()
	var room := OnlineService.room_snapshot
	var count := 0
	for data in room.get("players", []):
		if not data is Dictionary:
			continue
		var id := str(data.get("player_id", ""))
		if id.is_empty() or id == OnlineService.player_id:
			continue
		count += 1
		var is_muted := voice.muted.has(id)
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 46)
		var is_bot := bool(data.get("bot", false))
		var is_blocked := OnlineService.is_blocked(data)
		var status := "blocked" if is_blocked else "muted" if is_muted else ("talking" if voice.is_speaking(id) else ("mic on" if bool(_voice_on.get(id, false)) else ""))
		b.text = "  %s%s" % [str(data.get("display_name", "Player")), ("  •  " + status) if not status.is_empty() else ""]
		UIKit.style_button(b, Palette.PANEL if not is_muted else Color("3a2030"), Palette.TEXT if not is_muted else Palette.TEXT_MUTED, 1, 14)
		b.add_theme_font_size_override("font_size", 17)
		var seat := int(data.get("seat", 0))
		var dot := UIKit.color_dot(Palette.seat_color(clampi(seat, 0, Palette.SEAT_COLORS.size() - 1)), 12)
		dot.position = Vector2(8, 17)
		b.add_child(dot)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.add_child(b)
		_players_box.add_child(row)
		if is_bot:
			b.disabled = true
			continue
		b.pressed.connect(func() -> void:
			PlayerSheet.open(get_parent(), data, func(value: bool) -> void: set_player_muted(id, value), is_muted))
		if not is_blocked:
			var mute := UIKit.button("UNMUTE" if is_muted else "MUTE", UIKit.ButtonKind.SECONDARY, 46)
			mute.name = "Mute"
			mute.custom_minimum_size.x = 120
			mute.pressed.connect(set_player_muted.bind(id, not is_muted))
			row.add_child(mute)
	if count == 0:
		_players_box.add_child(UIKit.label("Nobody else is here yet.", 15, Palette.TEXT_MUTED))


func set_player_muted(player_id: String, value: bool) -> void:
	voice.set_muted(player_id, value)
	if value:
		OnlineService.muted_players[player_id] = true
	else:
		OnlineService.muted_players.erase(player_id)
	_refresh_players()


# --- Bubbles over the board --------------------------------------------------

## What players type stays as typed; the ready-made phrases show in the reader's language.
static func _readable(text: String) -> String:
	return Language.say(text) if text in PHRASES else text


func show_text_bubble(seat: int, text: String) -> void:
	text = _readable(text)
	var label := UIKit.label(text if text.length() <= 60 else text.substr(0, 57) + "...", 17, Palette.TEXT_DARK, HORIZONTAL_ALIGNMENT_CENTER, true)
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.custom_minimum_size = Vector2(150, 0)
	_bubble(seat, label, Color("fdfaf2"))


func show_emote(seat: int, id: String) -> void:
	if not id in EmoteIcon.IDS:
		return
	_bubble(seat, EmoteIcon.new(id, 64), Color(1, 1, 1, 0.92))


func _bubble(seat: int, inner: Control, bg: Color) -> void:
	var bubble := PanelContainer.new()
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.add_theme_stylebox_override("panel", UIKit.flat_style(bg, 18, Palette.seat_color(clampi(seat, 0, Palette.SEAT_COLORS.size() - 1)) if seat >= 0 else Palette.PANEL_BORDER, 3, 10))
	bubble.add_child(inner)
	add_child(bubble)
	if _panel != null:
		move_child(bubble, _backdrop.get_index())
	bubble.reset_size()
	var target := _anchor_rect(seat)
	var spot := Vector2(target.get_center().x - bubble.size.x * 0.5, target.end.y + 6.0)
	if target.get_center().y > size.y * 0.5:
		spot.y = target.position.y - bubble.size.y - 6.0
	spot.x = clampf(spot.x, 8.0, maxf(8.0, size.x - bubble.size.x - 8.0))
	spot.y = clampf(spot.y, 8.0, maxf(8.0, size.y - bubble.size.y - 8.0))
	bubble.position = spot
	bubble.pivot_offset = bubble.size * 0.5
	bubble.scale = Vector2(0.6, 0.6)
	var tween := bubble.create_tween()
	tween.tween_property(bubble, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_interval(BUBBLE_SECONDS)
	tween.tween_property(bubble, "modulate:a", 0.0, 0.3)
	tween.tween_callback(bubble.queue_free)


## Where a seat's card is, in this overlay's coordinates (the middle when unknown).
func _anchor_rect(seat: int) -> Rect2:
	if anchor_for_seat.is_valid():
		var anchor: Variant = anchor_for_seat.call(seat)
		if anchor is Control and is_instance_valid(anchor) and (anchor as Control).is_inside_tree():
			var r := (anchor as Control).get_global_rect()
			var inv := get_global_transform().affine_inverse()
			return Rect2(inv * r.position, r.size)
	return Rect2(size * 0.5 - Vector2(60, 30), Vector2(120, 60))


func _seat_of(player_id: String) -> int:
	for data in OnlineService.room_snapshot.get("players", []):
		if data is Dictionary and str(data.get("player_id", "")) == player_id:
			return int(data.get("seat", -1))
	return -1


func _on_speaking_changed(player_id: String, speaking: bool) -> void:
	var seat := OnlineService.local_seat if player_id == "me" else _seat_of(player_id)
	if seat < 0:
		return
	var badge: Control = _talking_badges.get(seat)
	if badge == null or not is_instance_valid(badge):
		badge = _GlyphIcon.new(Glyph.MIC)
		badge.custom_minimum_size = Vector2(30, 30)
		badge.size = Vector2(30, 30)
		(badge as _GlyphIcon).ring = true
		add_child(badge)
		_talking_badges[seat] = badge
	var r := _anchor_rect(seat)
	badge.position = Vector2(r.end.x - 34.0, r.position.y - 12.0)
	badge.visible = speaking
	if panel_open:
		_refresh_players()


## Simple chat, microphone and speaker pictures drawn in code (no emoji font).
class _GlyphIcon:
	extends Control
	var kind: int
	var ring := false

	func _init(p_kind: int) -> void:
		kind = p_kind
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		resized.connect(queue_redraw)

	func _draw() -> void:
		var s := minf(size.x, size.y)
		var o := (size - Vector2(s, s)) * 0.5
		var ink := Palette.TEXT
		var w := maxf(2.0, s * 0.07)
		if ring:
			draw_circle(o + Vector2(s, s) * 0.5, s * 0.5, Color("2fb457"))
			ink = Color.WHITE
		match kind:
			Glyph.CHAT:
				var r := Rect2(o + Vector2(s * 0.2, s * 0.24), Vector2(s * 0.6, s * 0.42))
				draw_style_box(UIKit.flat_style(ink, int(s * 0.12)), r)
				draw_colored_polygon(PackedVector2Array([o + Vector2(s * 0.32, s * 0.62), o + Vector2(s * 0.46, s * 0.62), o + Vector2(s * 0.3, s * 0.78)]), ink)
				for x in [0.36, 0.5, 0.64]:
					draw_circle(o + Vector2(s * x, s * 0.45), s * 0.04, Palette.PANEL_STRONG)
			Glyph.MIC, Glyph.MIC_OFF:
				draw_style_box(UIKit.flat_style(ink, int(s * 0.1)), Rect2(o + Vector2(s * 0.4, s * 0.2), Vector2(s * 0.2, s * 0.36)))
				var arc := PackedVector2Array()
				for i in 11:
					var t := PI * i / 10.0
					arc.append(o + Vector2(s * 0.5 - cos(t) * s * 0.18, s * 0.46 + sin(t) * s * 0.16))
				draw_polyline(arc, ink, w, true)
				draw_line(o + Vector2(s * 0.5, s * 0.62), o + Vector2(s * 0.5, s * 0.76), ink, w, true)
				draw_line(o + Vector2(s * 0.38, s * 0.77), o + Vector2(s * 0.62, s * 0.77), ink, w, true)
				if kind == Glyph.MIC_OFF:
					draw_line(o + Vector2(s * 0.24, s * 0.2), o + Vector2(s * 0.76, s * 0.8), Color("ff6b6b"), w * 1.2, true)
			Glyph.SPEAKER, Glyph.SPEAKER_OFF:
				draw_colored_polygon(PackedVector2Array([
					o + Vector2(s * 0.2, s * 0.4), o + Vector2(s * 0.32, s * 0.4), o + Vector2(s * 0.48, s * 0.26),
					o + Vector2(s * 0.48, s * 0.74), o + Vector2(s * 0.32, s * 0.6), o + Vector2(s * 0.2, s * 0.6)]), ink)
				if kind == Glyph.SPEAKER:
					for k in [0.14, 0.24]:
						var wave := PackedVector2Array()
						for i in 9:
							var a := -PI / 3.0 + (2.0 * PI / 3.0) * i / 8.0
							wave.append(o + Vector2(s * 0.5, s * 0.5) + Vector2(cos(a), sin(a)) * s * k)
						draw_polyline(wave, ink, w, true)
				else:
					draw_line(o + Vector2(s * 0.58, s * 0.38), o + Vector2(s * 0.8, s * 0.62), Color("ff6b6b"), w * 1.2, true)
					draw_line(o + Vector2(s * 0.8, s * 0.38), o + Vector2(s * 0.58, s * 0.62), Color("ff6b6b"), w * 1.2, true)
