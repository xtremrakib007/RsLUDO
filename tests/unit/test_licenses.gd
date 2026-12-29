extends "res://tests/test_case.gd"
## The Licenses page has the full text of everything it names.


func test_every_licence_has_its_text() -> void:
	var screen: Control = load(SceneRouter.SCREENS["licenses"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var signs := {"Godot Engine": "Permission is hereby granted", "Parts of Godot Engine": "FreeType", "Android libraries": "Apache License", "DejaVu Sans (symbols)": "Bitstream"}
	for heading: String in screen.call("headings"):
		screen.call("toggle", heading)
		var text := "\n".join(PackedStringArray(screen.call("texts", heading)))
		assert_true(text.length() > 900, heading + " is complete")
		assert_true(text.contains(signs.get(heading, "SIL OPEN FONT LICENSE")) or text.contains("SIL Open Font License"), heading)
		assert_true(((screen.get("_boxes")[heading] as Control).get_parent() as Control).visible)
	screen.queue_free()
	await tree.process_frame


func test_about_leads_there() -> void:
	var about: Control = load(SceneRouter.SCREENS["about"]).instantiate()
	tree.root.add_child(about)
	await tree.process_frame
	SceneRouter.last_requested = ""
	(about.find_child("Licenses", true, false) as Button).pressed.emit()
	assert_eq(SceneRouter.last_requested, "licenses")
	about.queue_free()
	await tree.process_frame


func test_the_texts_are_put_in_the_app() -> void:
	var presets := FileAccess.get_file_as_string("res://export_presets.cfg")
	assert_eq(presets.count("include_filter=\"assets/fonts/*.txt\""), 3)
