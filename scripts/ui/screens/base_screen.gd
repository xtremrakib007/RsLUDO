class_name BaseScreen
extends Control
## Common responsive screen frame with a scrollable content column.
## Scrolling keeps every action reachable on short screens and tablets.

const MAX_CONTENT_WIDTH := 760.0
const MIN_SIDE_MARGIN := 16
const MAX_SIDE_MARGIN := 32

var content: VBoxContainer
var _margin: MarginContainer
var _scroll: ScrollContainer
var _content_center: CenterContainer
var _toast: Control
var _screen_density: float = UIKit.DENSITY


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_background()
	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_margin)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = true
	_margin.add_child(_scroll)

	_content_center = CenterContainer.new()
	_content_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content_center)

	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	content.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	content.add_theme_constant_override("separation", 16)
	_content_center.add_child(content)

	resized.connect(_fit_layout)
	_fit_layout()
	build()
	# Keep each screen's main sections aligned in one centered responsive column.
	for child in content.get_children():
		if child is Control:
			(child as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_screen_density = _calculate_screen_density()
	_apply_visual_density(content)


## Shrinks authored UI dimensions consistently so phones do not feel oversized.
func _apply_visual_density(node: Node) -> void:
	for child in node.get_children():
		if child is Control:
			var control := child as Control
			if control.custom_minimum_size != Vector2.ZERO:
				control.custom_minimum_size *= _screen_density
			if control.has_theme_font_size_override("font_size"):
				control.add_theme_font_size_override("font_size", maxi(11, roundi(control.get_theme_font_size("font_size") * _screen_density)))
		_apply_visual_density(child)

func _fit_layout() -> void:
	if _margin == null or size.x <= 0.0:
		return
	var max_width := _max_content_width()
	var margins := _side_margins()
	var side := clampi(int(size.x * 0.04), margins.x, margins.y)
	if size.x > max_width:
		side = maxi(side, int((size.x - max_width) * 0.5))
	var vertical := clampi(int(size.y * 0.025), 10, 24)
	_margin.add_theme_constant_override("margin_left", side)
	_margin.add_theme_constant_override("margin_right", side)
	_margin.add_theme_constant_override("margin_top", vertical)
	_margin.add_theme_constant_override("margin_bottom", vertical)
	if content != null:
		content.custom_minimum_size.x = maxf(0.0, minf(max_width, size.x - side * 2.0))
		content.add_theme_constant_override("separation", clampi(int(size.x * 0.016), 8, 16))


## Smallest and largest gap at the left and right of the screen.
func _side_margins() -> Vector2i:
	return Vector2i(MIN_SIDE_MARGIN, MAX_SIDE_MARGIN)


## Widest the content column may grow. Screens with a game board allow more.
func _max_content_width() -> float:
	return MAX_CONTENT_WIDTH


func _calculate_screen_density() -> float:
	# Reference layout is 720×1280. Smaller viewports scale controls and text
	# together so buttons and labels stay within the visible screen.
	var width_ratio := size.x / 720.0
	var height_ratio := size.y / 1280.0
	return clampf(UIKit.DENSITY * minf(width_ratio, height_ratio), 0.72, UIKit.DENSITY)


func build() -> void:
	pass


func handle_back() -> void:
	pass


func add_header(title_text: String, show_back: bool = true) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	if show_back:
		var back := IconButton.new(IconButton.Icon.BACK)
		back.pressed.connect(handle_back)
		row.add_child(back)
	var heading := UIKit.title(title_text, 34, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(heading)
	if show_back:
		# Balance the back button so the page title remains truly centered.
		var balance := Control.new()
		balance.custom_minimum_size = Vector2(88, 88)
		row.add_child(balance)
	content.add_child(row)
	return row


func show_toast(message: String) -> void:
	if is_instance_valid(_toast):
		_toast.queue_free()
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIKit.flat_style(Color("111c37"), 20, Palette.PANEL_BORDER, 1, 16))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(UIKit.label(message, 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	panel.anchor_left = 0.08
	panel.anchor_right = 0.92
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_top = -180.0
	panel.offset_bottom = -110.0
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.modulate.a = 0.0
	add_child(panel)
	_toast = panel
	var tween := panel.create_tween()
	tween.tween_property(panel, "modulate:a", 1.0, 0.18)
	tween.tween_interval(2.0)
	tween.tween_property(panel, "modulate:a", 0.0, 0.25)
	tween.tween_callback(panel.queue_free)


func _build_background() -> void:
	var gradient := Gradient.new()
	gradient.set_color(0, Palette.BG_TOP)
	gradient.set_color(1, Palette.BG_BOTTOM)
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 8
	texture.height = 256
	texture.fill_from = Vector2(0.5, 0.0)
	texture.fill_to = Vector2(0.5, 1.0)
	var bg := TextureRect.new()
	bg.texture = texture
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var decor := Control.new()
	decor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	decor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	decor.draw.connect(func() -> void:
		var s := decor.size
		var spots := [Vector2(0.0, 0.08), Vector2(1.0, 0.22), Vector2(1.0, 0.92), Vector2(0.0, 0.78)]
		for seat in 4:
			var spot: Vector2 = spots[seat]
			decor.draw_circle(spot * s, s.x * 0.18, Color(Palette.seat_color(seat), 0.025))
	)
	decor.resized.connect(decor.queue_redraw)
	add_child(decor)
