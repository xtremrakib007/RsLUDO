class_name TokenButton
extends Button
## "Your token": your pawn as it looks now, and a tap to choose another one.

var _preview: PawnPreview
var _name: Label


func _init(compact: bool = false) -> void:
	name = "TokenButton"
	focus_mode = Control.FOCUS_NONE
	_preview = PawnPreview.new(AppState.avatar_seat, AppState.my_look())
	if compact:
		custom_minimum_size = Vector2(66, 66)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			add_theme_stylebox_override(state, UIKit.flat_style(Color("24397a"), 33, Palette.GOLD_BOTTOM, 3, 0))
		_preview.custom_minimum_size = Vector2.ZERO
		_preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_preview.offset_top = 8
		add_child(_preview)
	else:
		custom_minimum_size = Vector2(0, 84)
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			add_theme_stylebox_override(state, UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.45), 20, Color(Palette.GOLD_TOP, 0.35), 2, 0))
		var row := HBoxContainer.new()
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.offset_left = 14
		row.offset_right = -20
		row.add_theme_constant_override("separation", 12)
		_preview.custom_minimum_size = Vector2(66, 76)
		row.add_child(_preview)
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.alignment = BoxContainer.ALIGNMENT_CENTER
		texts.add_theme_constant_override("separation", 0)
		texts.add_child(UIKit.label("Your token", 14, Palette.TEXT_MUTED))
		_name = UIKit.title("", 20)
		texts.add_child(_name)
		row.add_child(texts)
		row.add_child(UIKit.title("CHANGE", 18, Palette.GOLD_TOP))
		UIKit.ignore_mouse_recursive(row)
		add_child(row)
	UIKit.add_press_feedback(self)
	AppState.token_changed.connect(_refresh)
	pressed.connect(_open_picker)
	_refresh()


## Just the pawn in a gold ring, for narrow bars.
static func small() -> TokenButton:
	return TokenButton.new(true)


func _refresh() -> void:
	_preview.wear_token()
	if _name != null:
		_name.text = Rewards.token_title(AppState.token_look, AppState.avatar)


func _open_picker() -> void:
	var host: Node = self
	while host != null and not host is BaseScreen:
		host = host.get_parent()
	TokenPicker.open(host if host != null else get_parent())
