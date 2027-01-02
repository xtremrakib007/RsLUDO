class_name HealthPanel
extends VBoxContainer
## How the online server is doing, on the Admin screen: what is wrong, the last day, and
## this version next to the one before. What to do about each alert: docs/RUNBOOK.md.

const BOOK := "https://github.com/xtremrakib007/RsLUDO/blob/main/docs/RUNBOOK.md"
const REGIONS := {"AF": "Africa", "AN": "Antarctica", "AS": "Asia", "EU": "Europe", "NA": "North America", "OC": "Oceania", "SA": "South America"}
const LIMITS := [["requests", "requests"], ["rows", "saves"], ["gb_s", "running time"]]

var _body: VBoxContainer


func _ready() -> void:
	name = "HealthPanel"
	add_theme_constant_override("separation", 10)
	add_child(UIKit.section_label("SERVER HEALTH"))
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	add_child(_body)
	_line(_body, "Sign in with the admin's Google account to see it.")
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(func(connected: bool, _detail: String) -> void:
		if connected:
			refresh())
	refresh()


func refresh() -> void:
	if OnlineService.is_admin():
		OnlineService.admin_server_health()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"ADMIN_HEALTH":
			show_report(message)
		"AUTH_OK":
			refresh()


func show_report(report: Dictionary) -> void:
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	var alerts: Array = report.get("alerts", [])
	var box := _card("All is well" if alerts.is_empty() else "Needs a look")
	for alert: Dictionary in alerts:
		_line(box, ("%s" if bool(alert.get("now", true)) else "%s (over now)") % str(alert.get("text", "")), Palette.GOLD_SOFT)
		_button(box, "WHAT TO DO", func() -> void: OS.shell_open("%s#%s" % [BOOK, str(alert.get("id", ""))]))
	_line(box, "%s, %s being played, %d of them separate." % [_many(report.get("connected_players", 0), "player online", "players online"), _many(report.get("active_matches", 0), "match", "matches"), int(report.get("own_matches", 0))])
	_line(box, "Version %s." % str(report.get("build", "unknown")))
	_button(box, "REFRESH", refresh)

	var day := {"counts": {}, "peak_players": 0}
	for hour: Dictionary in report.get("hours", []):
		for key: String in hour.counts:
			day.counts[key] = float(day.counts.get(key, 0)) + float(hour.counts[key])
		day.peak_players = maxi(int(day.peak_players), int(hour.peak_players))
	box = _card("Last 24 hours")
	_line(box, "Most players at once: %d" % int(day.peak_players))
	for text in lines_for(day):
		_line(box, text)

	var week: Dictionary = report.get("week", {})
	box = _card("Dice, last 7 days")
	_line(box, "Time from tap to answer for 95 of 100 rolls. Up to 500 ms is good.")
	_line(box, "Main server: %s" % speed(week.get("rolls")))
	_line(box, "Separate matches: %s" % speed(week.get("own_rolls")))
	var regions: Dictionary = week.get("regions", {})
	for region: String in regions:
		_line(box, "%s: %s" % [REGIONS.get(region, region), speed(regions[region])])

	var builds: Array = report.get("builds", [])
	if builds.size() > 1:
		box = _card("This version and the ones before")
		for build: Dictionary in builds:
			_line(box, "%s: dice %s, %d mistakes, %d dropped, %d matches" % [str(build.get("build", "unknown")), speed(build.get("rolls")), _count(build, "errors"), _count(build, "dropped"), _count(build, "finished")])

	var today: Dictionary = report.get("today", {})
	if today.has("limits"):
		box = _card("Cloudflare's free plan, today")
		for limit: Array in LIMITS:
			_line(box, "%s: at least %d%% used" % [str(limit[1]).capitalize(), used(today, limit[0])])
		_line(box, "At 100% the online game stops until 00:00 UTC.")


## What happened, in words.
static func lines_for(day: Dictionary) -> Array[String]:
	var out: Array[String] = []
	out.append("Matches: %d started, %d finished, %d with someone leaving" % [_count(day, "started"), _count(day, "finished"), _count(day, "abandoned")])
	var searches := _count(day, "searches")
	if searches > 0:
		out.append("Waiting for a quick match: %d seconds on average" % roundi(float(day.counts.get("wait_s", 0)) / searches))
	out.append("Connections lost in a match: %d, came back: %d" % [_count(day, "dropped"), _count(day, "back")])
	out.append("Mistakes in the server: %d, failed saves: %d" % [_count(day, "errors"), _count(day, "save_failed")])
	return out


## "300 ms (1200 rolls)"
static func speed(rolls: Variant) -> String:
	if not rolls is Dictionary:
		return "no rolls yet"
	return "%d ms (%d rolls)" % [int(rolls.get("p95_ms", 0)), int(rolls.get("rolls", 0))]


static func used(today: Dictionary, what: String) -> int:
	return floori(100.0 * float(today.get(what, 0)) / maxf(1.0, float(today.limits.get(what, 1))))


static func _count(slot: Dictionary, what: String) -> int:
	return int(slot.get("counts", {}).get(what, 0))


static func _many(n: Variant, one: String, many: String) -> String:
	return "%d %s" % [int(n), one if int(n) == 1 else many]


func _card(title: String) -> VBoxContainer:
	var card := UIKit.card(Palette.PANEL, 20, 14)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	card.add_child(column)
	column.add_child(UIKit.title(title, 20))
	_body.add_child(card)
	return column


func _line(box: Control, text: String, color: Color = Palette.TEXT_MUTED) -> void:
	box.add_child(UIKit.label(text, 16, color, HORIZONTAL_ALIGNMENT_LEFT, true))


func _button(box: Control, text: String, action: Callable) -> void:
	var button := UIKit.button(text, UIKit.ButtonKind.SECONDARY, 50)
	button.pressed.connect(action)
	box.add_child(button)
