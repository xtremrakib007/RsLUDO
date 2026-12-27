class_name HomeCarousel
extends VBoxContainer
## A banner on Home that shows one slide at a time and moves on every few seconds,
## with dots underneath. Each slide is {"title", "text", "icon", "tint", "action": Callable}.
## Tapping a slide or its dot works too. Only one slide is drawn at a time.

const SLIDE_SECONDS := 5.0

var slides: Array = []
var current := 0
var _banner: Button
var _icon_holder: CenterContainer
var _title: Label
var _text: Label
var _dots: HBoxContainer
var _timer: Timer


func _init(p_slides: Array = []) -> void:
	slides = p_slides
	add_theme_constant_override("separation", 8)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_banner = Button.new()
	_banner.name = "Banner"
	_banner.focus_mode = Control.FOCUS_NONE
	_banner.custom_minimum_size = Vector2(0, 150)
	_banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_banner.pressed.connect(_open_current)
	add_child(_banner)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 18
	row.offset_right = -14
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_child(row)
	_icon_holder = CenterContainer.new()
	_icon_holder.custom_minimum_size = Vector2(84, 0)
	_icon_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_icon_holder)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.add_theme_constant_override("separation", 2)
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(texts)
	_title = UIKit.title("", 23, Palette.GOLD_TOP)
	_title.add_theme_color_override("font_outline_color", Color(0.05, 0.05, 0.2, 0.8))
	_title.add_theme_constant_override("outline_size", 4)
	texts.add_child(_title)
	_text = UIKit.label("", 15, Color(1, 1, 1, 0.9), HORIZONTAL_ALIGNMENT_LEFT, true)
	texts.add_child(_text)
	UIKit.add_press_feedback(_banner)
	_dots = HBoxContainer.new()
	_dots.alignment = BoxContainer.ALIGNMENT_CENTER
	_dots.add_theme_constant_override("separation", 10)
	add_child(_dots)
	for i in slides.size():
		var dot := Button.new()
		dot.name = "Dot%d" % i
		dot.focus_mode = Control.FOCUS_NONE
		dot.custom_minimum_size = Vector2(22, 22)
		dot.pressed.connect(show_slide.bind(i))
		_dots.add_child(dot)
	_dots.visible = slides.size() > 1
	show_slide(0, false)
	if slides.size() > 1:
		_timer = Timer.new()
		_timer.wait_time = SLIDE_SECONDS
		_timer.timeout.connect(next)
		add_child(_timer)
		_timer.start()


func next() -> void:
	if not slides.is_empty():
		show_slide((current + 1) % slides.size())


func show_slide(index: int, animate: bool = true) -> void:
	if slides.is_empty():
		_banner.visible = false
		return
	current = clampi(index, 0, slides.size() - 1)
	if is_instance_valid(_timer):
		_timer.start()
	var slide: Dictionary = slides[current]
	var tint: Color = slide.get("tint", Color("3a3fb8"))
	var normal := GlossStyle.make(tint.lightened(0.08), tint.darkened(0.45), 24, 0)
	normal.border_color = Color(Palette.GOLD_TOP, 0.55)
	normal.border_width = 2.0
	normal.gloss = 0.14
	normal.shadow_color = Color(tint, 0.3)
	normal.shadow_size = 12.0
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		_banner.add_theme_stylebox_override(state, normal)
	for child in _icon_holder.get_children():
		child.queue_free()
	_icon_holder.add_child(GameIcon.new(int(slide.get("icon", GameIcon.Kind.STAR)), 72))
	_title.text = str(slide.get("title", ""))
	_text.text = str(slide.get("text", ""))
	for i in _dots.get_child_count():
		var dot := _dots.get_child(i) as Button
		var on := i == current
		var shown := StyleBoxFlat.new()
		shown.bg_color = Palette.GOLD_TOP if on else Color(1, 1, 1, 0.28)
		shown.set_corner_radius_all(6)
		# A small dot drawn in the middle of a bigger, easy-to-tap button.
		shown.set_expand_margin_all(-5)
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			dot.add_theme_stylebox_override(state, shown)
	if animate and Fx.can_draw() and is_inside_tree():
		_banner.modulate.a = 0.35
		var tween := _banner.create_tween()
		tween.tween_property(_banner, "modulate:a", 1.0, 0.28)


func _open_current() -> void:
	if slides.is_empty():
		return
	var action: Variant = (slides[current] as Dictionary).get("action")
	if action is Callable and (action as Callable).is_valid():
		(action as Callable).call()
