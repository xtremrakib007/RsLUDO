class_name TokenPicker
extends PopupCard
## Choose how your pawns look. Tapping a token only shows it; the button under the
## tokens wears it, or buys it with coins, so no coins go by accident.

var picked: String = ""
var _coins: Label
var _preview: PawnPreview
var _title: Label
var _action: Button
var _tiles: Dictionary = {}
var _notes: Dictionary = {}
var _pawns: Dictionary = {}


static func open(host: Node) -> TokenPicker:
	var popup := TokenPicker.new()
	popup.name = "TokenPicker"
	host.add_child(popup)
	popup._fill()
	return popup


func _fill() -> void:
	picked = AppState.token_look
	box.add_child(UIKit.title("CHOOSE YOUR TOKEN", 28, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	_coins = UIKit.label("", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	box.add_child(_coins)
	var holder := CenterContainer.new()
	_preview = PawnPreview.new(AppState.avatar_seat, AppState.my_look())
	_preview.custom_minimum_size = Vector2(150, 160)
	holder.add_child(_preview)
	box.add_child(holder)
	box.add_child(AvatarSwitch.new())
	AppState.token_changed.connect(func() -> void: pick(picked))
	_title = UIKit.title("", 24, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	box.add_child(_title)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	for entry in Rewards.TOKENS:
		grid.add_child(_tile(str(entry.id)))
	box.add_child(grid)
	_action = add_button("", UIKit.ButtonKind.PRIMARY, _on_action)
	_action.name = "TokenAction"
	add_button("CLOSE", UIKit.ButtonKind.GHOST, close)
	pick(picked)


func _tile(id: String) -> Button:
	var button := Button.new()
	button.name = "Token" + id.capitalize()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 116)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.offset_top = 6
	stack.offset_bottom = -8
	stack.add_theme_constant_override("separation", 0)
	var pawn := PawnPreview.new(AppState.avatar_seat, Rewards.look_with(id, AppState.avatar))
	_pawns[id] = pawn
	pawn.custom_minimum_size = Vector2(0, 60)
	pawn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(pawn)
	var note := UIKit.label("", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	stack.add_child(note)
	UIKit.ignore_mouse_recursive(stack)
	button.add_child(stack)
	button.pressed.connect(pick.bind(id))
	_tiles[id] = button
	_notes[id] = note
	return button


## Shows a token big, with what the button would do.
func pick(id: String) -> void:
	picked = id
	var entry := Rewards.token(id)
	_coins.text = "You have %d coins" % AppState.coins
	_preview.look = Rewards.look_with(id, AppState.avatar)
	_title.text = Rewards.token_title(id, AppState.avatar)
	for token_id in _tiles:
		(_pawns[token_id] as PawnPreview).look = Rewards.look_with(token_id, AppState.avatar)
		var style := UIKit.glass_style(18, 4)
		if token_id == id:
			style.border_color = Palette.GOLD_TOP
			style.border_width = 3.0
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			(_tiles[token_id] as Button).add_theme_stylebox_override(state, style)
		var owned: bool = token_id in AppState.owned_tokens
		var note: Label = _notes[token_id]
		note.text = "IN USE" if token_id == AppState.token_look else ("OWNED" if owned else "%d coins" % int(Rewards.token(token_id).price))
		note.add_theme_color_override("font_color", Palette.TEXT_MUTED if owned else Palette.GOLD_TOP)
	var missing := int(entry.price) - AppState.coins
	_action.disabled = false
	if id == AppState.token_look:
		_action.text = "IN USE"
		_action.disabled = true
	elif id in AppState.owned_tokens:
		_action.text = "USE THIS TOKEN"
	elif missing > 0:
		_action.text = "%d MORE COINS NEEDED" % missing
		_action.disabled = true
	else:
		_action.text = "BUY FOR %d COINS" % int(entry.price)


func _on_action() -> void:
	if AppState.use_token(picked):
		AudioManager.play_win()
		pick(picked)
