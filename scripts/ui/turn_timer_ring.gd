extends Control
## Online turn countdown: a ring around the dice that empties as the time to roll
## or move runs out, with the seconds left in a badge. Green, then amber, then red
## for the last seconds. The server decides when time is up; this only shows it.

const OK_COLOR := Color("3ddc84")
const WARN_COLOR := Color("ffb547")
const URGENT_COLOR := Color("ff4d4f")
## At or below this many seconds the ring turns red and pulses.
const URGENT_SECONDS := 3

## 1.0 = full time left, 0.0 = time is up.
var fraction: float = 0.0
var seconds_left: int = 0
var active: bool = false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


## Shows `left_ms` out of `total_ms`; a total of 0 or less hides the ring.
func set_time(left_ms: int, total_ms: int) -> void:
	var was := [active, seconds_left, snappedf(fraction, 0.01)]
	active = total_ms > 0
	if active:
		var left := clampi(left_ms, 0, total_ms)
		fraction = float(left) / float(total_ms)
		seconds_left = int(ceil(left / 1000.0))
	else:
		fraction = 0.0
		seconds_left = 0
	visible = active
	if was != [active, seconds_left, snappedf(fraction, 0.01)] or is_urgent():
		queue_redraw()


func is_urgent() -> bool:
	return active and seconds_left <= URGENT_SECONDS


func ring_color() -> Color:
	if is_urgent():
		return URGENT_COLOR
	return OK_COLOR if fraction > 0.5 else WARN_COLOR


func _draw() -> void:
	if not active:
		return
	var s := minf(size.x, size.y)
	var center := size * 0.5
	var width := maxf(3.0, s * 0.07)
	var radius := s * 0.5 - width * 0.5
	var color := ring_color()
	if is_urgent():
		# Pulse a little each second so the last seconds are hard to miss.
		color.a = 0.65 + 0.35 * absf(sin(Time.get_ticks_msec() / 160.0))
	draw_arc(center, radius, 0.0, TAU, 64, Color(0, 0, 0, 0.35), width, true)
	if fraction > 0.0:
		draw_arc(center, radius, -PI * 0.5, -PI * 0.5 + TAU * fraction, maxi(8, int(64 * fraction)), color, width, true)
	# Seconds badge at the bottom right of the ring.
	var badge_r := maxf(11.0, s * 0.2)
	var badge := center + Vector2(radius, radius) * 0.72
	draw_circle(badge, badge_r, Color(0.02, 0.04, 0.12, 0.92))
	draw_arc(badge, badge_r, 0.0, TAU, 24, color, maxf(1.5, width * 0.4), true)
	var font := get_theme_default_font()
	var font_size := int(badge_r * 1.1)
	var text := str(seconds_left)
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	draw_string(font, badge + Vector2(-text_size.x * 0.5, font.get_ascent(font_size) * 0.5 - font.get_descent(font_size) * 0.25), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Palette.TEXT)
