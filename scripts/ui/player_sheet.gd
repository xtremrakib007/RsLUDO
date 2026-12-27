class_name PlayerSheet
extends PopupCard
## What you can do about another player: add as a friend, mute (during a match),
## block, or report. Opened from the match chat, the players online and the friends list.
## The answers from the server show as short notes on the screen below (BaseScreen).

const REASONS := [
	{"id": "chat", "title": "Rude or harmful messages"},
	{"id": "voice", "title": "Rude or harmful voice chat"},
	{"id": "name", "title": "Offensive player name"},
	{"id": "cheating", "title": "Cheating"},
	{"id": "other", "title": "Something else"},
]
const MAX_NOTE := 120

## player_id (someone online or in your match) and/or account_id, display_name, signed_in.
var player: Dictionary = {}
## Set during a match: called with (muted: bool).
var on_mute: Callable
var is_muted := false
var _note: LineEdit
var _also_block: CheckBox


static func open(host: Node, p_player: Dictionary, mute_action: Callable = Callable(), muted: bool = false) -> PlayerSheet:
	var sheet := PlayerSheet.new()
	sheet.name = "PlayerSheet"
	sheet.player = p_player
	sheet.on_mute = mute_action
	sheet.is_muted = muted
	host.add_child(sheet)
	sheet._show_actions()
	return sheet


## Whether "Add friend" makes sense: both have accounts and are not friends or blocked.
static func can_befriend(p_player: Dictionary) -> bool:
	return OnlineService.is_signed_in() and (bool(p_player.get("signed_in", false)) or not str(p_player.get("account_id", "")).is_empty()) \
		and not OnlineService.is_friend(p_player) and not OnlineService.is_blocked(p_player)


func _name() -> String:
	return str(player.get("display_name", "Player"))


func _show_actions() -> void:
	clear_box()
	box.add_child(UIKit.title(_name(), 28, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	var blocked := OnlineService.is_blocked(player)
	if on_mute.is_valid() and not blocked:
		add_button("UNMUTE" if is_muted else "MUTE IN THIS MATCH", UIKit.ButtonKind.SECONDARY, func() -> void:
			on_mute.call(not is_muted)
			close())
	if can_befriend(player):
		add_button("ADD FRIEND", UIKit.ButtonKind.PRIMARY, func() -> void:
			OnlineService.add_friend(player)
			close())
	elif OnlineService.is_friend(player):
		var remove := add_button("REMOVE FRIEND", UIKit.ButtonKind.SECONDARY, func() -> void: pass)
		remove.pressed.connect(_confirm.bind(remove, "TAP AGAIN TO REMOVE", func() -> void: OnlineService.remove_friend(player)))
	elif not OnlineService.is_signed_in() and not blocked:
		box.add_child(UIKit.label("Sign in to add friends.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	if blocked:
		add_button("UNBLOCK", UIKit.ButtonKind.SECONDARY, func() -> void:
			OnlineService.unblock_player(player)
			close())
	else:
		var block := add_button("BLOCK", UIKit.ButtonKind.SECONDARY, func() -> void: pass)
		block.pressed.connect(_confirm.bind(block, "TAP AGAIN TO BLOCK", func() -> void: OnlineService.block_player(player)))
		box.add_child(UIKit.label("Blocking stops chat, voice, invites and friend requests between you, and random matches together. They are not told.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	add_button("REPORT", UIKit.ButtonKind.SECONDARY, _show_reasons)
	add_button("CLOSE", UIKit.ButtonKind.GHOST, close)


## Needs a second tap, so nobody is blocked or removed by accident.
func _confirm(button: Button, question: String, action: Callable) -> void:
	if button.text != question:
		button.text = question
		return
	action.call()
	close()


func _show_reasons() -> void:
	clear_box()
	box.add_child(UIKit.title("Report %s" % _name(), 26, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label("What is wrong?", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	for reason in REASONS:
		add_button(str(reason.title), UIKit.ButtonKind.SECONDARY, _show_note.bind(str(reason.id), str(reason.title)))
	add_button("BACK", UIKit.ButtonKind.GHOST, _show_actions)


func _show_note(reason: String, title_text: String) -> void:
	clear_box()
	box.add_child(UIKit.title("Report %s" % _name(), 26, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label(title_text, 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	_note = LineEdit.new()
	_note.placeholder_text = "What happened? (optional)"
	_note.max_length = MAX_NOTE
	_note.custom_minimum_size.y = 56
	box.add_child(_note)
	if not OnlineService.is_blocked(player):
		_also_block = CheckBox.new()
		_also_block.text = "Also block this player"
		_also_block.button_pressed = true
		_also_block.focus_mode = Control.FOCUS_NONE
		_also_block.add_theme_font_size_override("font_size", 18)
		box.add_child(_also_block)
	box.add_child(UIKit.label("The game's admin sees your report with this player's latest messages in your match. Voice is never recorded, so describe what was said.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	add_button("SEND REPORT", UIKit.ButtonKind.PRIMARY, _send_report.bind(reason))
	add_button("BACK", UIKit.ButtonKind.GHOST, _show_reasons)


func _send_report(reason: String) -> void:
	# Blocked first, so the note that stays on the screen is the one about the report.
	if is_instance_valid(_also_block) and _also_block.button_pressed:
		OnlineService.block_player(player)
	OnlineService.report_player(player, reason, _note.text.strip_edges())
	close()
