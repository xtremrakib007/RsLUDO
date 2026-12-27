class_name BaseScreen
extends Control
## Common responsive screen frame with a scrollable content column.
## Scrolling keeps every action reachable on short screens and tablets.

const MAX_CONTENT_WIDTH := 760.0
const MIN_SIDE_MARGIN := 16
const MAX_SIDE_MARGIN := 32

## Requests whose errors show as a short note on whatever screen is open.
const FRIEND_REQUESTS: Array[String] = ["FRIEND_REQUEST", "FRIEND_ACCEPT", "FRIEND_DECLINE", "FRIEND_REMOVE", "BLOCK_PLAYER", "UNBLOCK_PLAYER", "REPORT_PLAYER"]

var content: VBoxContainer
var _margin: MarginContainer
var _scroll: ScrollContainer
var _touch_scroller: TouchScroller
var _content_center: VBoxContainer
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
	# Phone-style scrolling: drag anywhere on the page, and it glides when let go.
	_touch_scroller = TouchScroller.new(_scroll)
	add_child(_touch_scroller)

	# Content starts at the top of tall phones (no empty band above the title);
	# a few screens such as the splash and results stay centred.
	_content_center = VBoxContainer.new()
	_content_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_center.alignment = BoxContainer.ALIGNMENT_CENTER if _center_vertically() else BoxContainer.ALIGNMENT_BEGIN
	_scroll.add_child(_content_center)

	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	content.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	content.add_theme_constant_override("separation", 16)
	_content_center.add_child(content)

	resized.connect(_fit_layout)
	_fit_layout()
	build()
	# Sections fade and grow in one after another once the layout has settled.
	call_deferred("_play_entrance")
	# The column is only as tall as what it holds; the scroll area handles the rest.
	content.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	# Keep each screen's main sections aligned in one centered responsive column.
	for child in content.get_children():
		if child is Control:
			(child as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_screen_density = _calculate_screen_density()
	_apply_visual_density(content)
	# Cup news reaches the player on any screen.
	OnlineService.message_received.connect(_on_online_notice)


## How an invite from another player shows here: "popup", "toast" or "none".
func _invite_style() -> String:
	return "popup"


func _on_online_notice(message: Dictionary) -> void:
	if str(message.get("type", "")) == "INVITE" and is_inside_tree():
		match _invite_style():
			"popup":
				InvitePopup.open(self)
			"toast":
				show_toast("%s Open Online to join." % InvitePopup.text_for(message))
		return
	var text := online_notice_text(message)
	if not text.is_empty() and is_inside_tree():
		show_toast(text)


## A short note for cup news: your match opened, or the admin answered your request.
static func online_notice_text(message: Dictionary) -> String:
	match str(message.get("type", "")):
		"TOURNAMENT_CALL":
			var minutes := maxi(1, int(ceil(int(message.get("checkin_ms_left", 0)) / 60000.0)))
			return "Your cup match against %s is open! Open Tournaments and tap READY within %d min, or you lose by walkover." % [str(message.get("opponent_name", "your opponent")), minutes]
		"TOURNAMENT_REQUEST_ANSWERED":
			var cup := str(message.get("tournament_name", "the cup"))
			if bool(message.get("approved", false)):
				return "You're in %s! Watch Tournaments for your match time." % cup
			return "The admin declined your request to join %s." % cup
		"FRIEND_REQUESTED":
			return "%s wants to be your friend. Open Friends to answer." % str(message.get("display_name", "A player"))
		"FRIEND_REQUEST_SENT":
			return "Friend request sent to %s." % str(message.get("display_name", "the player"))
		"FRIEND_ADDED":
			return "You and %s are friends now." % str(message.get("display_name", "the player"))
		"PLAYER_BLOCKED":
			return "%s is blocked." % str(message.get("display_name", "The player"))
		"REPORT_SENT":
			return "Thanks. Your report about %s was sent to the admin." % str(message.get("display_name", "the player"))
		"REPORT_RECEIVED":
			return "New report about %s. Open Tournaments, then ADMIN." % str(message.get("display_name", "a player"))
		"CHAT_MUTED":
			var days := int(message.get("days", 1))
			return "The game's admin paused your chat for %d day%s after a report. You can still play." % [days, "" if days == 1 else "s"]
		"ERROR":
			if str(message.get("request", "")) in FRIEND_REQUESTS:
				return OnlineService.error_text(message)
		"CUP_PRIZES":
			var won := int(message.get("coins", 0))
			return ("Cup prize: +%d coins!" % won) if won > 0 else ""
		"CUP_MESSAGE":
			var m: Dictionary = message.get("message", {}) if message.get("message") is Dictionary else {}
			if str(m.get("from", "")) == "admin" and not OnlineService.is_admin():
				return "Message from the admin about %s: %s" % [str(message.get("tournament_name", "your cup")), str(m.get("text", ""))]
			if str(m.get("from", "")) == "player" and OnlineService.is_admin():
				return "%s sent you a message about %s." % [str(m.get("display_name", "A player")), str(message.get("tournament_name", "a cup"))]
	return ""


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
	_margin.add_theme_constant_override("margin_top", vertical + _safe_top_inset())
	_margin.add_theme_constant_override("margin_bottom", vertical + _bottom_reserve())
	if content != null:
		content.custom_minimum_size.x = maxf(0.0, minf(max_width, size.x - side * 2.0))
		content.add_theme_constant_override("separation", clampi(int(size.x * 0.016), 8, 16))
		if _fills_screen():
			# At least as tall as the visible area, so a section can soak up the spare room.
			content.custom_minimum_size.y = maxf(0.0, size.y - (vertical + _safe_top_inset()) - (vertical + _bottom_reserve()))


## Fades the screen's sections in one after another. Screens can turn it off.
func _play_entrance() -> void:
	if not _entrance_enabled() or content == null or not is_inside_tree():
		return
	Fx.enter(content.get_children(), 0.02, 0.04 if Fx.full() else 0.025)


## False for screens that bring their content in their own way.
func _entrance_enabled() -> bool:
	return true


## True for screens whose content should sit in the middle of the screen
## instead of starting at the top.
func _center_vertically() -> bool:
	return false


## Space taken by a notch or status bar at the top, in screen units.
func _safe_top_inset() -> int:
	if not OS.has_feature("mobile"):
		return 0
	var screen_size := DisplayServer.screen_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if screen_size.y <= 0 or safe.position.y <= 0:
		return 0
	return clampi(int(safe.position.y * size.y / float(screen_size.y)), 0, 80)


## True for screens laid out like a game lobby: the content column fills the screen's
## height and sections marked to expand share the spare room.
func _fills_screen() -> bool:
	return false


## Room kept free under the scrolling content for a bar fixed to the bottom of the screen.
func _bottom_reserve() -> int:
	return 0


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
	var heading := UIKit.title(title_text, 38, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A short gold bar under the title.
	heading.draw.connect(func() -> void:
		var w := 54.0 * _screen_density
		var bar := Rect2(Vector2((heading.size.x - w) * 0.5, heading.size.y - 4.0), Vector2(w, 4.0))
		# A soft glow that fades out to each side, then the gold bar on top.
		var glow_w := w * 3.0
		var cx := heading.size.x * 0.5
		var y := bar.position.y + 2.0
		var clear := Color(Palette.GOLD_TOP, 0.0)
		var glow := Color(Palette.GOLD_TOP, 0.35)
		heading.draw_polygon(PackedVector2Array([Vector2(cx - glow_w * 0.5, y), Vector2(cx, y - 1.0), Vector2(cx + glow_w * 0.5, y), Vector2(cx, y + 1.0)]), PackedColorArray([clear, glow, clear, glow]))
		heading.draw_style_box(UIKit.flat_style(Palette.ACCENT, 2, Color(0, 0, 0, 0), 0, 0), bar)
	)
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
	var toast_style := UIKit.glass_style(22, 16)
	toast_style.top_color = Color("26386e")
	toast_style.bottom_color = Color("141f45")
	toast_style.border_color = Color(Palette.GOLD_TOP, 0.45)
	panel.add_theme_stylebox_override("panel", toast_style)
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
	# Rises into place with a little overshoot.
	# Offsets, not the position: a long text has not wrapped yet, so its height is not known.
	for side in ["offset_top", "offset_bottom"]:
		var rest: float = panel.get(side)
		tween.parallel().tween_property(panel, side, rest, 0.32).from(rest + 40.0).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_interval(2.0)
	tween.tween_property(panel, "modulate:a", 0.0, 0.25)
	tween.tween_callback(panel.queue_free)


func _build_background() -> void:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	gradient.colors = PackedColorArray([Palette.BG_TOP, Palette.BG_MID, Palette.BG_BOTTOM])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 8
	texture.height = 256
	texture.fill_from = Vector2(0.5, 0.0)
	texture.fill_to = Vector2(0.5, 1.0)
	var cool_glow := _glow_texture(Palette.BG_GLOW, 0.34)
	var warm_glow := _glow_texture(Palette.BG_GLOW_WARM, 0.10)
	# The whole background (colours, lights, dots) is one still picture, drawn once,
	# so the phone fills the screen behind the content only once a frame.
	var decor := StillPicture.new(func(canvas: Control) -> void:
		var s := canvas.size
		canvas.draw_texture_rect(texture, Rect2(Vector2.ZERO, s), false)
		# Soft light from the top, and a faint warm one at the lower corner.
		var glow := maxf(s.x * 1.5, 700.0)
		canvas.draw_texture_rect(cool_glow, Rect2(Vector2((s.x - glow) * 0.5, -glow * 0.55), Vector2(glow, glow)), false)
		var warm := glow * 0.8
		canvas.draw_texture_rect(warm_glow, Rect2(Vector2(-warm * 0.45, s.y - warm * 0.5), Vector2(warm, warm)), false)
		# Very faint dot grid, fading out towards the bottom.
		var step := 44.0
		var y := step * 0.5
		while y < s.y:
			var a := 0.05 * (1.0 - y / s.y)
			var x := step * (0.5 if int(y / step) % 2 == 0 else 1.0)
			while x < s.x:
				canvas.draw_circle(Vector2(x, y), 1.6, Color(1, 1, 1, a))
				x += step
			y += step
		# The four Ludo colours glow very faintly from the corners.
		var spots := [Vector2(0.0, 0.10), Vector2(1.0, 0.28), Vector2(1.0, 0.94), Vector2(0.0, 0.76)]
		for seat in 4:
			var spot: Vector2 = spots[seat]
			canvas.draw_circle(spot * s, s.x * 0.20, Color(Palette.seat_color(seat), 0.03))
		_paint_backdrop(canvas)
	)
	decor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	decor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(decor)
	# Lights that drift slowly and specks that float up, so the screen feels alive.
	# Only with full effects: on light effects the background stays still.
	if Fx.full() and _ambient_enabled():
		var ambient := AmbientLayer.new()
		ambient.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(ambient)


## Extra still drawing on the background, such as the light under a game board.
func _paint_backdrop(_canvas: Control) -> void:
	pass


## False for screens that keep the background still (game boards).
func _ambient_enabled() -> bool:
	return true


static func _glow_texture(color: Color, strength: float) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([Color(color, strength), Color(color, strength * 0.35), Color(color, 0.0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = 256
	texture.height = 256
	return texture
