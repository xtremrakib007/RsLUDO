extends Node
## Applies the shared UI theme to the whole app.


func _ready() -> void:
	get_tree().root.theme = build_theme()


static func build_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = UIKit.body_font()
	theme.default_font_size = 24
	theme.set_color("font_color", "Label", Palette.TEXT)
	theme.set_stylebox("panel", "PanelContainer", UIKit.glass_style(28, 24))

	# Text fields look sunk into the glass, with a gold ring while typing.
	var field := UIKit.flat_style(Palette.FIELD, 20, Color(0.66, 0.76, 1.0, 0.22), 2, 18)
	var field_focus := UIKit.flat_style(Color(0.03, 0.07, 0.18, 0.75), 20, Palette.ACCENT, 2, 18)
	field_focus.shadow_color = Color(Palette.ACCENT, 0.22)
	field_focus.shadow_size = 8
	theme.set_stylebox("normal", "LineEdit", field)
	theme.set_stylebox("focus", "LineEdit", field_focus)
	theme.set_stylebox("read_only", "LineEdit", UIKit.flat_style(Color(Palette.FIELD, 0.3), 20, Color(1, 1, 1, 0.08), 2, 18))
	theme.set_color("font_color", "LineEdit", Palette.TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", Color(Palette.TEXT_MUTED, 0.6))
	theme.set_color("caret_color", "LineEdit", Palette.ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(Palette.ACCENT, 0.35))
	theme.set_font_size("font_size", "LineEdit", 24)

	# Plain buttons (and drop-down pickers) get the raised secondary look.
	var button_normal := UIKit.raised_style(Palette.BUTTON_BOTTOM.lightened(0.06), 22, false, 16)
	var button_pressed := UIKit.raised_style(Palette.BUTTON_BOTTOM.lightened(0.06), 22, true, 16)
	for type in ["Button", "OptionButton"]:
		theme.set_stylebox("normal", type, button_normal)
		var hover := button_normal.copy_style()
		hover.top_color = hover.top_color.lightened(0.08)
		theme.set_stylebox("hover", type, hover)
		theme.set_stylebox("pressed", type, button_pressed)
		theme.set_stylebox("hover_pressed", type, button_pressed)
		theme.set_stylebox("disabled", type, UIKit.flat_style(Color(0.3, 0.35, 0.5, 0.25), 22, Color(0, 0, 0, 0), 0, 16))
		theme.set_stylebox("focus", type, StyleBoxEmpty.new())
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			theme.set_color(state, type, Palette.TEXT)
		theme.set_font("font", type, UIKit.title_font())
	theme.set_constant("arrow_margin", "OptionButton", 18)

	# Drop-down lists.
	var popup := UIKit.flat_style(Color("17234c"), 18, Palette.GLASS_BORDER, 2, 10)
	popup.shadow_color = Color(0, 0, 0, 0.45)
	popup.shadow_size = 16
	theme.set_stylebox("panel", "PopupMenu", popup)
	theme.set_stylebox("hover", "PopupMenu", UIKit.flat_style(Color(Palette.ACCENT, 0.22), 12, Color(0, 0, 0, 0), 0, 8))
	theme.set_color("font_color", "PopupMenu", Palette.TEXT)
	theme.set_color("font_hover_color", "PopupMenu", Palette.GOLD_TOP)
	theme.set_font_size("font_size", "PopupMenu", 24)
	theme.set_constant("v_separation", "PopupMenu", 14)

	# Sliders: gold fill on a dark groove with a bright knob.
	var groove := UIKit.flat_style(Color(0, 0, 0, 0.35), 8, Color(0, 0, 0, 0), 0, 0)
	groove.content_margin_top = 5
	groove.content_margin_bottom = 5
	var fill := UIKit.flat_style(Palette.ACCENT, 8, Color(0, 0, 0, 0), 0, 0)
	fill.content_margin_top = 5
	fill.content_margin_bottom = 5
	theme.set_stylebox("slider", "HSlider", groove)
	theme.set_stylebox("grabber_area", "HSlider", fill)
	theme.set_stylebox("grabber_area_highlight", "HSlider", fill)
	theme.set_icon("grabber", "HSlider", _knob_texture(30, Palette.GOLD_TOP))
	theme.set_icon("grabber_highlight", "HSlider", _knob_texture(30, Color.WHITE))

	# Slim scroll bars that do not draw attention.
	var bar := UIKit.flat_style(Color(1, 1, 1, 0.0), 6, Color(0, 0, 0, 0), 0, 0)
	var grabber := UIKit.flat_style(Color(1, 1, 1, 0.18), 6, Color(0, 0, 0, 0), 0, 0)
	grabber.content_margin_left = 3
	grabber.content_margin_right = 3
	theme.set_stylebox("scroll", "VScrollBar", bar)
	theme.set_stylebox("grabber", "VScrollBar", grabber)
	theme.set_stylebox("grabber_highlight", "VScrollBar", grabber)
	theme.set_stylebox("grabber_pressed", "VScrollBar", grabber)

	# Check boxes and toggles keep the default shapes, in the app's colours.
	for type in ["CheckBox", "CheckButton"]:
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			theme.set_color(state, type, Palette.TEXT)
		for box in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			theme.set_stylebox(box, type, StyleBoxEmpty.new())
	return theme


## Round slider knob drawn into an image (so no picture files are needed).
static func _knob_texture(diameter: int, color: Color) -> Texture2D:
	var image := Image.create(diameter, diameter, false, Image.FORMAT_RGBA8)
	var r := diameter * 0.5
	for y in diameter:
		for x in diameter:
			var d := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			var a := clampf(r - 0.5 - d, 0.0, 1.0)
			if a <= 0.0:
				continue
			var shade := color.lerp(Palette.GOLD_BOTTOM, clampf(float(y) / diameter, 0.0, 1.0) * 0.6)
			if d > r - 3.0:
				shade = Color.WHITE
			image.set_pixel(x, y, Color(shade, a))
	return ImageTexture.create_from_image(image)
