extends "res://tests/test_case.gd"
## Server health on the Admin screen.


func _texts(node: Node) -> String:
	var out := ""
	for child in node.get_children():
		if child is Label or child is Button:
			out += str(child.get("text")) + "\n"
		out += _texts(child)
	return out


func _report() -> Dictionary:
	# As it arrives: every number is a float.
	return JSON.parse_string(JSON.stringify({
		"type": "ADMIN_HEALTH", "build": "bbb", "connected_players": 1, "active_matches": 3, "own_matches": 1, "alerts": [],
		"hours": [{"counts": {"started": 4, "finished": 3, "searches": 2, "wait_s": 9}, "peak_players": 7}, {"counts": {"started": 1, "errors": 2}, "peak_players": 5}],
		"week": {"rolls": {"rolls": 1200, "p95_ms": 300}, "own_rolls": null, "regions": {"AS": {"rolls": 900, "p95_ms": 300}}},
		"builds": [{"build": "bbb", "counts": {}, "rolls": null}, {"build": "aaa", "counts": {"errors": 2}, "rolls": {"rolls": 9, "p95_ms": 400}}],
		"today": {"requests": 1000, "rows": 71500, "gb_s": 0, "limits": {"requests": 100000, "rows": 100000, "gb_s": 13000}}}))


func test_report_is_shown_in_words() -> void:
	var panel := HealthPanel.new()
	tree.root.add_child(panel)
	panel.show_report(_report())
	var text := _texts(panel)
	for part in ["All is well", "1 player online, 3 matches being played, 1 of them separate.", "Most players at once: 7", "5 started, 3 finished", "5 seconds on average", "Main server: 300 ms (1200 rolls)", "Separate matches: no rolls yet", "Asia: 300 ms (900 rolls)", "aaa: dice 400 ms (9 rolls), 2 mistakes", "Saves: at least 71% used"]:
		assert_true(part in text, part)
	panel.free()


func test_alerts_come_first_with_what_to_do() -> void:
	var report := _report()
	report.alerts = [{"id": "server_busy", "text": "Could not keep up.", "now": true}, {"id": "errors", "text": "Mistakes.", "now": false}]
	report.today.erase("limits")
	var panel := HealthPanel.new()
	tree.root.add_child(panel)
	panel.show_report(report)
	var text := _texts(panel)
	assert_true("Needs a look" in text and "Could not keep up." in text and "Mistakes. (over now)" in text)
	assert_eq(text.count("WHAT TO DO"), 2)
	assert_false("free plan" in text, "paid plan: no daily limits")
	panel.free()
