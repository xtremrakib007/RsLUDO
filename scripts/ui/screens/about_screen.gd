extends BaseScreen
## Product information and a short overview of the current game.

func build() -> void:
	add_header("About RS Ludo")
	var hero := UIKit.card(Palette.PANEL, 28, 24)
	var hero_content := VBoxContainer.new()
	hero_content.alignment = BoxContainer.ALIGNMENT_CENTER
	hero_content.add_theme_constant_override("separation", 12)
	var pawns := HBoxContainer.new()
	pawns.alignment = BoxContainer.ALIGNMENT_CENTER
	pawns.add_theme_constant_override("separation", 4)
	for seat in BoardLayout.SEAT_COUNT:
		var pawn := PawnPreview.new(seat)
		pawn.custom_minimum_size = Vector2(68, 82)
		pawns.add_child(pawn)
	hero_content.add_child(pawns)
	hero_content.add_child(UIKit.title("RS Ludo", 42, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	hero_content.add_child(UIKit.label("A friendly board-game experience for family and friends.", 22, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	hero.add_child(hero_content)
	content.add_child(hero)

	content.add_child(UIKit.section_label("Game modes"))
	content.add_child(_info_card("Classic Ludo", "Play the traditional Ludo game with 2 to 6 players on one device."))
	content.add_child(_info_card("Snakes & Ladders", "Roll the dice, climb ladders and avoid sliding down snakes. Choose from the available boards."))

	content.add_child(UIKit.section_label("Current features"))
	content.add_child(_info_card("Play offline", "Play locally with friends or computer-controlled players. Guest progress is stored on this device."))
	content.add_child(_info_card("Online play", "Classic Ludo online: quick match, private rooms, invites to friends and recent players, email or Google accounts with saved stats, and free-entry tournaments."))

	var version := str(ProjectSettings.get_setting("application/config/version", "0.1.0"))
	content.add_child(UIKit.label("Version %s" % version, 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	var licenses := UIKit.button("LICENSES", UIKit.ButtonKind.GHOST, 56)
	licenses.name = "Licenses"
	licenses.pressed.connect(SceneRouter.goto.bind("licenses"))
	content.add_child(licenses)
	content.add_child(UIKit.label("Thank you for playing RS Ludo!", 20, Palette.ACCENT, HORIZONTAL_ALIGNMENT_CENTER, true))


func _info_card(heading: String, description: String) -> Control:
	var card := UIKit.card(Palette.PANEL, 22, 18)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	column.add_child(UIKit.title(heading, 24))
	column.add_child(UIKit.label(description, 19, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	card.add_child(column)
	return card


func handle_back() -> void:
	SceneRouter.goto("home")
