class_name UIKit
extends RefCounted
## Small factory for consistently styled UI pieces.

enum ButtonKind { PRIMARY, SECONDARY, GHOST }

static var _title_font: FontVariation
static var _body_font: FontVariation
static var _section_font: FontVariation
const DENSITY := 0.90
const TITLE_FONT_PATH := "res://assets/fonts/Fredoka.ttf"
const BODY_FONT_PATH := "res://assets/fonts/Nunito.ttf"


static func flat_style(bg: Color, radius: int = 24, border: Color = Color(0, 0, 0, 0), border_width: int = 0, padding: int = 20) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(radius)
	if border_width > 0:
		style.border_color = border
		style.set_border_width_all(border_width)
	style.set_content_margin_all(padding)
	style.anti_aliasing = true
	return style


## Rounded display face for titles and buttons (Fredoka, SIL Open Font License).
static func title_font() -> FontVariation:
	if _title_font == null:
		_title_font = variable_font(TITLE_FONT_PATH, 600)
	return _title_font


## Friendly, readable face for body text (Nunito, SIL Open Font License).
static func body_font() -> FontVariation:
	if _body_font == null:
		_body_font = variable_font(BODY_FONT_PATH, 700)
	return _body_font


## Small capitals for section headings, spaced out a little.
static func section_font() -> FontVariation:
	if _section_font == null:
		_section_font = variable_font(TITLE_FONT_PATH, 560)
		_section_font.spacing_glyph = 2
	return _section_font


## Loads a variable font at the given weight. Symbols the font lacks (such as
## ⚙ or ★) fall back to Godot's built-in font.
static func variable_font(path: String, weight: int) -> FontVariation:
	var variation := FontVariation.new()
	var base: Font = load(path) if ResourceLoader.exists(path) else null
	if base == null:
		variation.base_font = ThemeDB.fallback_font
		variation.variation_embolden = 0.9 if weight >= 600 else 0.3
		return variation
	if base is FontFile and (base as FontFile).fallbacks.is_empty():
		(base as FontFile).fallbacks = [ThemeDB.fallback_font]
	variation.base_font = base
	var tag := TextServerManager.get_primary_interface().name_to_tag("wght")
	variation.variation_opentype = {tag: weight}
	return variation


static func label(text: String, font_size: int = 28, color: Color = Palette.TEXT, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", maxi(12, font_size))
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", body_font())
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


static func title(text: String, font_size: int = 48, color: Color = Palette.TEXT, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := label(text, font_size, color, align)
	l.add_theme_font_override("font", title_font())
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l


static func section_label(text: String) -> Label:
	var l := label(text.to_upper(), 20, Palette.GOLD_SOFT)
	l.add_theme_font_override("font", section_font())
	# A thin gold line after the words that fades out towards the right.
	l.draw.connect(func() -> void:
		var font := l.get_theme_font("font")
		var text_width := font.get_string_size(l.atr(l.text), HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
		var start := text_width + 14.0
		if l.horizontal_alignment != HORIZONTAL_ALIGNMENT_LEFT or start > l.size.x - 24.0:
			return
		var y := roundf(l.size.y * 0.5) + 1.0
		var line := PackedVector2Array([Vector2(start, y - 1.0), Vector2(l.size.x, y - 1.0), Vector2(l.size.x, y + 1.0), Vector2(start, y + 1.0)])
		l.draw_polygon(line, PackedColorArray([Color(Palette.GOLD_SOFT, 0.55), Color(Palette.GOLD_SOFT, 0.0), Color(Palette.GOLD_SOFT, 0.0), Color(Palette.GOLD_SOFT, 0.55)]))
	)
	return l


## Frosted-glass panel face used for cards and the default PanelContainer.
static func glass_style(radius: int = 28, padding: int = 24) -> GlossStyle:
	var style := GlossStyle.make(Palette.GLASS_TOP, Palette.GLASS_BOTTOM, radius, padding)
	style.border_color = Palette.GLASS_BORDER
	style.border_width = 1.5
	style.gloss = 0.05
	style.shadow_color = Color(0, 0, 0, 0.32)
	style.shadow_size = 14.0
	style.shadow_offset = Vector2(0, 8)
	return style


## Raised, glossy button face in any colour. `pressed` sinks it onto its lip.
static func raised_style(bg: Color, radius: int = 30, pressed: bool = false, padding: int = 20) -> GlossStyle:
	var style := GlossStyle.make(bg.lightened(0.16), bg.darkened(0.10), radius, padding)
	style.lip_color = bg.darkened(0.5)
	style.border_color = Color(1, 1, 1, 0.20)
	style.border_width = 1.5
	style.gloss = 0.16
	style.shadow_color = Color(0, 0, 0, 0.30)
	style.shadow_size = 10.0
	style.shadow_offset = Vector2(0, 6)
	_set_lip(style, pressed)
	return style


## The gold face of main buttons, with a warm glow.
static func gold_style(radius: int = 30, pressed: bool = false, padding: int = 20) -> GlossStyle:
	var style := GlossStyle.make(Palette.GOLD_TOP, Palette.GOLD_BOTTOM, radius, padding)
	style.lip_color = Palette.GOLD_LIP
	style.border_color = Color(1, 0.97, 0.85, 0.55)
	style.border_width = 1.5
	style.gloss = 0.28
	style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.30)
	style.shadow_size = 14.0
	style.shadow_offset = Vector2(0, 6)
	_set_lip(style, pressed)
	return style


static func _set_lip(style: GlossStyle, pressed: bool) -> void:
	var top := style.get_content_margin(SIDE_TOP)
	var bottom := style.get_content_margin(SIDE_BOTTOM)
	if pressed:
		style.lip = 2.0
		style.shadow_size *= 0.5
		style.set_content_margin(SIDE_TOP, top + 3.0)
		style.set_content_margin(SIDE_BOTTOM, bottom + 2.0)
	else:
		style.lip = 5.0
		style.set_content_margin(SIDE_BOTTOM, bottom + 5.0)


## Applies raised styles for every state of a button.
static func style_raised_button(b: BaseButton, normal: GlossStyle, pressed: GlossStyle) -> void:
	var hover := normal.copy_style()
	hover.top_color = hover.top_color.lightened(0.08)
	hover.bottom_color = hover.bottom_color.lightened(0.08)
	var disabled := normal.copy_style()
	disabled.top_color = Color(0.36, 0.42, 0.60, 0.42)
	disabled.bottom_color = Color(0.22, 0.27, 0.42, 0.42)
	disabled.lip_color = Color(0.10, 0.12, 0.22, 0.45)
	disabled.border_color = Color(1, 1, 1, 0.08)
	disabled.gloss = 0.0
	disabled.shadow_size = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


static func button(text: String, kind: int = ButtonKind.PRIMARY, min_height: int = 78) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, min_height)
	b.focus_mode = Control.FOCUS_NONE
	match kind:
		ButtonKind.PRIMARY:
			style_raised_button(b, gold_style(), gold_style(30, true))
			_button_text_colors(b, Palette.TEXT_DARK)
			# Main buttons catch the light now and then.
			Fx.add_shine(b, 30)
		ButtonKind.SECONDARY:
			var normal := GlossStyle.make(Palette.BUTTON_TOP, Palette.BUTTON_BOTTOM, 30, 20)
			normal.lip_color = Palette.BUTTON_LIP
			normal.border_color = Color(0.75, 0.84, 1.0, 0.26)
			normal.gloss = 0.08
			normal.shadow_color = Color(0, 0, 0, 0.30)
			normal.shadow_size = 10.0
			var pressed := normal.copy_style()
			_set_lip(normal, false)
			_set_lip(pressed, true)
			style_raised_button(b, normal, pressed)
			_button_text_colors(b, Palette.TEXT)
		ButtonKind.GHOST:
			style_button(b, Color(0, 0, 0, 0), Palette.GOLD_SOFT)
	b.add_theme_font_size_override("font_size", 23)
	b.add_theme_font_override("font", title_font())
	add_press_feedback(b)
	return b


## Styles a button in any colour. Opaque colours get the raised, glossy look;
## transparent ones stay flat (text-only buttons).
static func style_button(b: Button, bg: Color, fg: Color, border_width: int = 0, radius: int = 30, border: Color = Palette.PANEL_BORDER) -> void:
	if bg.a >= 0.5:
		var normal := raised_style(bg, radius)
		var pressed := raised_style(bg, radius, true)
		if border_width > 0 and border != Palette.PANEL_BORDER:
			normal.border_color = border
			pressed.border_color = border
		style_raised_button(b, normal, pressed)
	else:
		b.add_theme_stylebox_override("normal", flat_style(bg, radius, border, border_width))
		b.add_theme_stylebox_override("hover", flat_style(Color(1, 1, 1, 0.06), radius, border, border_width))
		b.add_theme_stylebox_override("pressed", flat_style(Color(1, 1, 1, 0.10), radius, border, border_width))
		b.add_theme_stylebox_override("hover_pressed", flat_style(Color(1, 1, 1, 0.10), radius, border, border_width))
		b.add_theme_stylebox_override("disabled", flat_style(Color(bg, bg.a * 0.4), radius))
		b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_button_text_colors(b, fg)


static func _button_text_colors(b: Button, fg: Color) -> void:
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(state, fg)
	b.add_theme_color_override("font_disabled_color", Color(Palette.TEXT, 0.45))
	if fg.get_luminance() > 0.5:
		b.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.30))
		b.add_theme_constant_override("shadow_offset_y", 2)
		b.add_theme_constant_override("shadow_offset_x", 0)


## Slight shrink while a button is held down, and a small lift under the mouse
## pointer on computers.
static func add_press_feedback(b: BaseButton) -> void:
	b.resized.connect(func() -> void: b.pivot_offset = b.size * 0.5)
	b.button_down.connect(func() -> void: _scale_to(b, 0.94))
	b.button_up.connect(func() -> void: _scale_to(b, 1.04 if _hover_lift() and b.is_hovered() else 1.0, true))
	if _hover_lift():
		b.mouse_entered.connect(func() -> void:
			if not b.disabled and not b.button_pressed:
				_scale_to(b, 1.04))
		b.mouse_exited.connect(func() -> void: _scale_to(b, 1.0))


## True where there is a mouse pointer (computers), not on touch screens.
static func _hover_lift() -> bool:
	return not OS.has_feature("mobile") and not OS.has_feature("web_android") and not OS.has_feature("web_ios")


static func _scale_to(control: Control, target: float, spring: bool = false) -> void:
	if not control.is_inside_tree():
		return
	var tween := control.create_tween()
	if spring:
		# Springs back a little past its size when let go, which feels bouncy.
		tween.tween_property(control, "scale", Vector2(target, target), 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		tween.tween_property(control, "scale", Vector2(target, target), 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


static func card(bg: Color = Palette.PANEL, radius: int = 28, padding: int = 24) -> PanelContainer:
	var panel := PanelContainer.new()
	var style := glass_style(radius, roundi(padding * DENSITY))
	if bg != Palette.PANEL:
		style.top_color = Color(bg.lightened(0.10), maxf(bg.a, 0.85))
		style.bottom_color = Color(bg.darkened(0.12), maxf(bg.a, 0.88))
	panel.add_theme_stylebox_override("panel", style)
	return panel


static func color_dot(color: Color, diameter: float = 32.0) -> Control:
	var dot := Control.new()
	dot.custom_minimum_size = Vector2(diameter, diameter)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.draw.connect(func() -> void:
		var r := minf(dot.size.x, dot.size.y) * 0.5
		dot.draw_circle(dot.size * 0.5, r, color)
		dot.draw_arc(dot.size * 0.5, r - 1.5, 0.0, TAU, 32, Color(1, 1, 1, 0.85), 3.0, true)
	)
	return dot


## Address of the privacy policy, or "" until it is published (then no links to it are shown).
static func privacy_url() -> String:
	return str(ProjectSettings.get_setting("rsludo/online/privacy_url", ""))


static func spacer(expand_vertical: bool = true) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand_vertical:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	else:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


## Lets clicks pass through every child so the parent button receives them.
static func ignore_mouse_recursive(node: Node) -> void:
	for child in node.get_children():
		if child is Control:
			(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		ignore_mouse_recursive(child)


## A gold coin picture (drawn, so it does not depend on emoji fonts).
static func coin_texture(diameter: int = 32) -> Texture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.55, 0.72, 0.86, 0.9])
	gradient.colors = PackedColorArray([Color("fff3a6"), Color("ffcf3f"), Color("e0a21b"), Color("b87a0e"), Color(0.72, 0.48, 0.05, 0.0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = diameter
	texture.height = diameter
	return texture


static func coin_icon(diameter: int = 32) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = coin_texture(diameter)
	rect.custom_minimum_size = Vector2(diameter, diameter)
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect
