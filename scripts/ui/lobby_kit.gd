class_name LobbyKit
extends RefCounted
## Pieces of the game-lobby layout shared by Home and the play-mode picker:
## the coin pill, small side buttons with a count badge, round variation medallions
## and the bottom menu bar.


## Dark pill with the coin balance and a gold plus. The amount label is named "Amount".
static func coin_pill(amount: int, on_press: Callable) -> Button:
	var pill := Button.new()
	pill.name = "CoinPill"
	pill.focus_mode = Control.FOCUS_NONE
	pill.custom_minimum_size = Vector2(170, 56)
	var style := UIKit.flat_style(Color(0.02, 0.04, 0.14, 0.62), 28, Color(Palette.GOLD_TOP, 0.35), 2, 0)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		pill.add_theme_stylebox_override(state, style)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 6
	row.offset_right = -6
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(row)
	var coin := UIKit.coin_icon(40)
	coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(coin)
	var label := UIKit.title(short_number(amount), 21, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	label.name = "Amount"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(plus_badge(34))
	pill.pressed.connect(on_press)
	UIKit.add_press_feedback(pill)
	return pill


static func set_coin_pill(pill: Button, amount: int) -> void:
	if is_instance_valid(pill):
		var label := pill.find_child("Amount", true, false) as Label
		if label != null:
			label.text = short_number(amount)


## 950 -> "950", 14900 -> "14.9K", 2300000 -> "2.3M".
static func short_number(n: int) -> String:
	if absi(n) >= 1000000:
		return _trim("%.1f" % (n / 1000000.0)) + "M"
	if absi(n) >= 10000:
		return _trim("%.1f" % (n / 1000.0)) + "K"
	return str(n)


static func _trim(text: String) -> String:
	return text.trim_suffix(".0")


## A small gold circle with a plus, as on the coin pill.
static func plus_badge(diameter: float) -> Control:
	var plus := Control.new()
	plus.custom_minimum_size = Vector2(diameter, diameter)
	plus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plus.draw.connect(func() -> void:
		var c := plus.size * 0.5
		var r := minf(plus.size.x, plus.size.y) * 0.5
		plus.draw_circle(c, r, Palette.GOLD_LIP)
		plus.draw_circle(c - Vector2(0, r * 0.08), r * 0.88, Palette.GOLD_BOTTOM)
		var w := maxf(2.0, r * 0.3)
		plus.draw_line(c + Vector2(-r * 0.45, -r * 0.08), c + Vector2(r * 0.45, -r * 0.08), Color.WHITE, w)
		plus.draw_line(c + Vector2(0, -r * 0.53), c + Vector2(0, r * 0.37), Color.WHITE, w)
	)
	return plus


## A red count bubble pinned to the top-right corner of its parent. Hidden when text is "".
static func badge(text: String) -> Label:
	var bubble := Label.new()
	bubble.name = "Badge"
	bubble.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bubble.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bubble.add_theme_font_override("font", UIKit.title_font())
	bubble.add_theme_font_size_override("font_size", 17)
	bubble.add_theme_color_override("font_color", Color.WHITE)
	var style := UIKit.flat_style(Color("e3342f"), 16, Color.WHITE, 2, 0)
	style.content_margin_left = 8
	style.content_margin_right = 8
	bubble.add_theme_stylebox_override("normal", style)
	bubble.custom_minimum_size = Vector2(32, 32)
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	bubble.offset_left = -26
	bubble.offset_right = 8
	bubble.offset_top = -10
	bubble.offset_bottom = 22
	bubble.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	set_badge(bubble, text)
	return bubble


static func set_badge(bubble: Label, text: String) -> void:
	if is_instance_valid(bubble):
		bubble.text = text
		bubble.visible = not text.is_empty()


static func count_text(n: int) -> String:
	return "" if n <= 0 else ("9+" if n > 9 else str(n))


## A small square button with an icon and a caption ribbon, for the sides of Home.
static func side_button(icon_kind: int, caption: String, tint: Color, badge_text: String = "") -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(96, 96)
	var normal := UIKit.raised_style(tint, 22, false, 4)
	var pressed := UIKit.raised_style(tint, 22, true, 4)
	for style in [normal, pressed]:
		style.border_color = Color(1, 1, 1, 0.35)
		style.border_width = 2.0
		style.gloss = 0.22
	UIKit.style_raised_button(button, normal, pressed)
	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 0)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(stack)
	var holder := CenterContainer.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(GameIcon.new(icon_kind, 48))
	stack.add_child(holder)
	var label := UIKit.title(caption, 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	label.add_theme_color_override("font_outline_color", tint.darkened(0.55))
	label.add_theme_constant_override("outline_size", 4)
	stack.add_child(label)
	button.add_child(badge(badge_text))
	UIKit.add_press_feedback(button)
	return button


## A round medallion for a game variation: gold and glowing when picked, dim otherwise.
class Medallion extends Control:
	var icon_kind: int = GameIcon.Kind.STAR
	var picked := false:
		set(value):
			picked = value
			if _icon != null:
				_icon.modulate = Color.WHITE if picked else Color(0.72, 0.78, 0.95, 0.75)
			queue_redraw()
	var _icon: GameIcon

	func _init(p_icon_kind: int = GameIcon.Kind.STAR) -> void:
		icon_kind = p_icon_kind
		custom_minimum_size = Vector2(104, 104)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _ready() -> void:
		_icon = GameIcon.new(icon_kind, 52)
		add_child(_icon)
		resized.connect(_place)
		_place()
		picked = picked

	func _place() -> void:
		var side := minf(size.x, size.y) * 0.5
		_icon.size = Vector2(side, side)
		_icon.position = (size - _icon.size) * 0.5
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 3.0
		if picked:
			draw_circle(c, r, Color(Palette.GOLD_BOTTOM, 0.25))
			draw_circle(c, r * 0.9, Palette.GOLD_LIP)
			draw_circle(c - Vector2(0, r * 0.05), r * 0.84, Palette.GOLD_BOTTOM)
			draw_circle(c - Vector2(0, r * 0.08), r * 0.7, Color("3b3a8a"))
			draw_arc(c, r, 0.0, TAU, 48, Palette.GOLD_TOP, 3.0, true)
		else:
			draw_circle(c, r * 0.9, Color(0.02, 0.04, 0.14, 0.6))
			draw_circle(c - Vector2(0, r * 0.05), r * 0.8, Color("1f2f66"))
			draw_arc(c, r * 0.9, 0.0, TAU, 48, Color(1, 1, 1, 0.18), 2.0, true)


## The bottom menu: one button per item, the current one raised in gold.
## Items are {"id", "title", "icon", "badge"}. Each button is named "Nav" + id.
static func nav_bar(items: Array, current_id: String, on_pick: Callable) -> PanelContainer:
	var bar := PanelContainer.new()
	bar.name = "BottomNav"
	var style := GlossStyle.make(Color("1d2b66"), Color("0b1236"), 0, 0)
	style.border_color = Color(Palette.GOLD_TOP, 0.35)
	style.border_width = 2.0
	style.gloss = 0.08
	style.shadow_color = Color(0, 0, 0, 0.45)
	style.shadow_size = 14.0
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 4
	style.content_margin_bottom = 6
	bar.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	bar.add_child(row)
	for item in items:
		var id := str(item.id)
		var current := id == current_id
		var button := Button.new()
		button.name = "Nav" + id.capitalize().replace(" ", "")
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_stretch_ratio = 1.25 if current else 1.0
		button.custom_minimum_size = Vector2(0, 104)
		var look: StyleBox = StyleBoxEmpty.new()
		if current:
			var glow := GlossStyle.make(Color("4a4bc4"), Color("23287a"), 22, 0)
			glow.border_color = Color(Palette.GOLD_TOP, 0.7)
			glow.border_width = 2.0
			glow.gloss = 0.16
			look = glow
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			button.add_theme_stylebox_override(state, look)
		var stack := VBoxContainer.new()
		stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		stack.add_theme_constant_override("separation", 2)
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(stack)
		var holder := CenterContainer.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := GameIcon.new(int(item.icon), 56 if current else 46)
		if not current:
			icon.modulate = Color(1, 1, 1, 0.85)
		holder.add_child(icon)
		stack.add_child(holder)
		stack.add_child(UIKit.title(str(item.title), 17 if current else 15, Palette.GOLD_TOP if current else Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
		button.add_child(badge(str(item.get("badge", ""))))
		if not current:
			button.pressed.connect(on_pick.bind(id))
			UIKit.add_press_feedback(button)
		row.add_child(button)
	return bar
