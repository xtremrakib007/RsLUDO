extends BaseScreen
## First-launch welcome: play as a guest, or sign in to an online account.


func build() -> void:
	content.alignment = BoxContainer.ALIGNMENT_CENTER

	var pawns := HBoxContainer.new()
	pawns.alignment = BoxContainer.ALIGNMENT_CENTER
	pawns.add_theme_constant_override("separation", 8)
	for seat in BoardLayout.SEAT_COUNT:
		var preview := PawnPreview.new(seat)
		preview.custom_minimum_size = Vector2(120, 140)
		pawns.add_child(preview)
	content.add_child(pawns)

	content.add_child(UIKit.title("Welcome to RS Ludo", 52, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	content.add_child(UIKit.label("Play Ludo and Snakes & Ladders with family and friends on one device.", 30, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	content.add_child(UIKit.spacer(false))

	var guest := UIKit.button("Play as Guest")
	guest.pressed.connect(_on_guest)
	content.add_child(guest)

	var sign_in := UIKit.button("Sign in / Create account", UIKit.ButtonKind.SECONDARY)
	sign_in.pressed.connect(_on_sign_in)
	content.add_child(sign_in)
	content.add_child(UIKit.label("An online account saves your wins and lets you enter tournaments. You can sign in any time later from the Online screen.", 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))

	content.add_child(UIKit.label("As a guest, your name and progress stay on this device.", 24, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))


func _on_guest() -> void:
	AppState.create_guest_profile()
	SceneRouter.goto("home")


func _on_sign_in() -> void:
	if not AppState.has_profile():
		AppState.create_guest_profile()
	# The account screen needs a server address; the online screen asks for it first.
	SceneRouter.goto("account" if not OnlineService.server_url().is_empty() else "online")


func handle_back() -> void:
	get_tree().quit()


func _center_vertically() -> bool:
	return true
