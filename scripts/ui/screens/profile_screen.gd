extends BaseScreen
## Editable local guest profile. Online identity providers are deliberately not simulated.

var _name_input: LineEdit
var _avatar_choice: OptionButton

func build() -> void:
	add_header("Player Profile")
	var hero := UIKit.card(Palette.PANEL, 24, 20)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	var preview := PawnPreview.new(AppState.avatar_seat)
	preview.custom_minimum_size = Vector2(120, 130)
	column.add_child(preview)
	column.add_child(UIKit.title(AppState.guest_name if AppState.has_profile() else "Guest Player", 28, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	hero.add_child(column)
	content.add_child(hero)
	content.add_child(UIKit.section_label("DISPLAY NAME"))
	_name_input = LineEdit.new()
	_name_input.text = AppState.guest_name
	_name_input.placeholder_text = "Enter your player name"
	_name_input.max_length = 18
	_name_input.custom_minimum_size.y = 58
	content.add_child(_name_input)
	content.add_child(UIKit.section_label("PAWN AVATAR"))
	_avatar_choice = OptionButton.new()
	for i in BoardLayout.SEAT_COUNT:
		_avatar_choice.add_item(Palette.seat_name(i).capitalize(), i)
	_avatar_choice.select(clampi(AppState.avatar_seat, 0, BoardLayout.SEAT_COUNT - 1))
	_avatar_choice.custom_minimum_size.y = 56
	content.add_child(_avatar_choice)
	var save := UIKit.button("SAVE PROFILE")
	save.pressed.connect(_save)
	content.add_child(save)
	content.add_child(UIKit.label("This profile is stored on this device. It is not an online account.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))

func _save() -> void:
	var entered := _name_input.text.strip_edges()
	if entered.is_empty():
		show_toast("Please enter a player name.")
		return
	AppState.guest_name = entered
	AppState.avatar_seat = _avatar_choice.get_selected_id()
	AppState.save_profile()
	show_toast("Profile saved on this device.")

func handle_back() -> void:
	SceneRouter.goto("home")
