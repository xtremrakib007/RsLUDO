extends BaseScreen
## Editable local guest profile, with a link to the online account screen.

var _name_input: LineEdit
var _avatar_choice: OptionButton

func build() -> void:
	add_header("Player Profile")
	var hero := UIKit.card(Palette.PANEL, 24, 20)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	var preview := PawnPreview.new(AppState.avatar_seat, AppState.my_look())
	AppState.token_changed.connect(preview.wear_token)
	preview.custom_minimum_size = Vector2(120, 130)
	column.add_child(preview)
	column.add_child(UIKit.title(AppState.guest_name if AppState.has_profile() else "Guest Player", 28, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	column.add_child(UIKit.label("%d matches  •  %d wins  •  %d coins" % [AppState.games_played, AppState.games_won, AppState.coins], 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	hero.add_child(column)
	content.add_child(hero)
	content.add_child(UIKit.section_label("DISPLAY NAME"))
	_name_input = LineEdit.new()
	_name_input.text = AppState.guest_name
	_name_input.placeholder_text = "Enter your player name"
	_name_input.max_length = 18
	_name_input.custom_minimum_size.y = 58
	content.add_child(_name_input)
	content.add_child(UIKit.section_label("AVATAR"))
	content.add_child(AvatarSwitch.new())
	content.add_child(UIKit.section_label("YOUR TOKEN"))
	content.add_child(TokenButton.new())
	content.add_child(UIKit.section_label("PICTURE COLOUR"))
	_avatar_choice = OptionButton.new()
	for i in BoardLayout.SEAT_COUNT:
		_avatar_choice.add_item(Palette.seat_name(i).capitalize(), i)
	_avatar_choice.select(clampi(AppState.avatar_seat, 0, BoardLayout.SEAT_COUNT - 1))
	_avatar_choice.custom_minimum_size.y = 56
	content.add_child(_avatar_choice)
	var save := UIKit.button("SAVE PROFILE")
	save.pressed.connect(_save)
	content.add_child(save)
	content.add_child(UIKit.label("Your stats, coins, rewards and unfinished game are saved on this device, and to your account when you are signed in, so they follow you to a new phone. Online wins, history and tournaments live on your account.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	var online_label := "ONLINE ACCOUNT: %s" % str(OnlineService.account.get("display_name", "")) if OnlineService.is_signed_in() else "SIGN IN TO ONLINE ACCOUNT"
	var online := UIKit.button(online_label, UIKit.ButtonKind.SECONDARY, 60)
	online.pressed.connect(SceneRouter.goto.bind("account" if not OnlineService.server_url().is_empty() else "online"))
	content.add_child(online)

func _save() -> void:
	var entered := _name_input.text.strip_edges()
	if entered.is_empty():
		show_toast("Please enter a player name.")
		return
	AppState.guest_name = entered
	AppState.avatar_seat = _avatar_choice.get_selected_id()
	AppState.save_profile()
	# Guests play online under this name; accounts have their own.
	if OnlineService.is_connected_to_server() and not OnlineService.is_signed_in():
		OnlineService.update_display_name(entered)
	show_toast("Profile saved on this device.")

func handle_back() -> void:
	SceneRouter.goto("home")
