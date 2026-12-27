class_name ReportsPanel
extends VBoxContainer
## Player reports on the Admin screen: what was reported, what the player wrote, and
## the admin's answers. Muting pauses a player's chat, reactions and voice, not their games.

const OUTCOMES := {"dismiss": "Dismissed", "mute_1": "Muted for 1 day", "mute_7": "Muted for 7 days", "mute_30": "Muted for 30 days", "reset_name": "Name reset"}
const ANSWERS := [["MUTE 1 DAY", "mute_1"], ["MUTE 7 DAYS", "mute_7"], ["RESET NAME", "reset_name"], ["DISMISS", "dismiss"]]


func _ready() -> void:
	name = "ReportsPanel"
	add_theme_constant_override("separation", 10)
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(func(connected: bool, _detail: String) -> void:
		if connected:
			_refresh())
	show_reports([], 0)
	_refresh()


func _refresh() -> void:
	if OnlineService.is_admin():
		OnlineService.admin_list_reports()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"ADMIN_REPORTS":
			show_reports(message.get("reports", []), int(message.get("open_count", 0)))
		"REPORT_RECEIVED", "AUTH_OK":
			_refresh()


func show_reports(reports: Array, open_count: int) -> void:
	for child in get_children():
		child.queue_free()
	add_child(UIKit.section_label("PLAYER REPORTS (%d)" % open_count))
	if open_count == 0:
		add_child(UIKit.label("No reports waiting.", 16, Palette.TEXT_MUTED))
	for r in reports:
		if r is Dictionary:
			add_child(_report_card(r))


static func reason_text(id: String) -> String:
	for reason in PlayerSheet.REASONS:
		if reason.id == id:
			return str(reason.title)
	return "Something else"


func _report_card(r: Dictionary) -> Control:
	var open := str(r.get("status", "")) == "OPEN"
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	card.add_child(column)
	column.add_child(UIKit.title(str(r.get("target_name", "Player")), 20))
	var times := int(r.get("times_reported", 1))
	var info := "%s  •  reported by %s" % [reason_text(str(r.get("reason", ""))), str(r.get("reporter_name", "a player"))]
	if times > 1:
		info += "  •  %d reports in 90 days" % times
	column.add_child(UIKit.label(info, 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	var id := str(r.get("report_id", ""))
	if open:
		if not str(r.get("note", "")).is_empty():
			column.add_child(UIKit.label("Note: %s" % str(r.note), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		var messages: Array = r.get("messages", []) if r.get("messages") is Array else []
		if messages.is_empty():
			column.add_child(UIKit.label("They wrote nothing in that match.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		for m in messages:
			column.add_child(UIKit.label("They wrote: %s" % str(m.get("text", "")), 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 8)
		for answer in ANSWERS:
			var b := UIKit.button(str(answer[0]), UIKit.ButtonKind.SECONDARY, 48)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.pressed.connect(OnlineService.admin_answer_report.bind(id, str(answer[1])))
			grid.add_child(b)
		column.add_child(grid)
	else:
		column.add_child(UIKit.label(str(OUTCOMES.get(str(r.get("outcome", "")), "Closed")), 15, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
	if r.get("muted_until") != null:
		var unmute := UIKit.button("END MUTE NOW", UIKit.ButtonKind.GHOST, 46)
		unmute.pressed.connect(OnlineService.admin_answer_report.bind(id, "unmute"))
		column.add_child(unmute)
	return card
