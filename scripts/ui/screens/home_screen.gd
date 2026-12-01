extends BaseScreen
## Home: choose Classic or Snake Ludo. Online features are shown as
## "coming soon" and do nothing else; there is no fake online functionality.

const EXIT_CONFIRM_MS := 2000
const ONLINE_FEATURES := ["Quick Match", "Create Room", "Join Room", "Friends"]

var _last_back_ms: int = -EXIT_CONFIRM_MS


func build() -> void:
	content.add_child(_profile_header())
	content.add_child(UIKit.section_label("Play on this device"))
	for mode in ModeRegistry.all_modes():
		var card := ModeCard.new(mode)
		card.pressed.connect(_open_mode.bind(mode.id))
		content.add_child(card)

	content.add_child(UIKit.section_label("Online - coming soon"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	for feature in ONLINE_FEATURES:
		grid.add_child(_coming_soon_tile(feature))
	content.add_child(grid)

	var bottom := GridContainer.new()
	bottom.columns = 2
	bottom.add_theme_constant_override("h_separation", 12)
	bottom.add_theme_constant_override("v_separation", 12)
	for item in ["Profile", "Settings", "Rules", "About"]:
		var b := UIKit.button(item, UIKit.ButtonKind.SECONDARY, 68)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 24)
		if item == "About":
			b.pressed.connect(SceneRouter.goto.bind("about"))
		else:
			b.pressed.connect(show_toast.bind("%s arrives in a later update." % item))
		bottom.add_child(b)
	content.add_child(bottom)


func _profile_header() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	var avatar := PawnPreview.new(0)
	avatar.custom_minimum_size = Vector2(88, 88)
	row.add_child(avatar)
	var names := VBoxContainer.new()
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var display_name: String = AppState.guest_name if AppState.has_profile() else "Guest"
	names.add_child(UIKit.title(display_name, 34))
	names.add_child(UIKit.label("Playing offline as a guest", 20, Palette.TEXT_MUTED))
	row.add_child(names)
	return row


func _coming_soon_tile(feature: String) -> Button:
	var tile := UIKit.button(feature, UIKit.ButtonKind.SECONDARY, 92)
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tile.add_theme_font_size_override("font_size", 24)
	tile.add_theme_color_override("font_color", Palette.TEXT_MUTED)
	var badge := PanelContainer.new()
	badge.add_theme_stylebox_override("panel", UIKit.flat_style(Palette.ACCENT, 12, Color(0, 0, 0, 0), 0, 6))
	badge.add_child(UIKit.title("SOON", 14, Palette.TEXT_DARK, HORIZONTAL_ALIGNMENT_CENTER))
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.anchor_left = 1.0
	badge.anchor_right = 1.0
	badge.offset_left = -72.0
	badge.offset_right = -10.0
	badge.offset_top = 8.0
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tile.add_child(badge)
	UIKit.ignore_mouse_recursive(tile)
	tile.pressed.connect(show_toast.bind("%s needs online play, which is coming in a future update." % feature))
	return tile


func _open_mode(mode_id: String) -> void:
	AppState.pending_mode_id = mode_id
	SceneRouter.goto("player_select")


func handle_back() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_back_ms < EXIT_CONFIRM_MS:
		get_tree().quit()
		return
	_last_back_ms = now
	show_toast("Press back again to exit.")
