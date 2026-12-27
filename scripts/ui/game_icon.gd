class_name GameIcon
extends Control
## Small icons drawn in code, used instead of emoji: emoji are missing from the
## game's font (and from the web version), where they show up as empty boxes.

enum Kind { DICE, SNAKE, TROPHY, GIFT, STAR, GLOBE, PAUSE, MENU, HOME, PERSON, PEOPLE, HEART, PODIUM, VIDEO, BOLT, CLOSE, COIN_STAR, KEY, SWORDS }

var kind: int = Kind.DICE
var tint: Color = Color.WHITE


func _init(p_kind: int = Kind.DICE, diameter: float = 40.0, p_tint: Color = Color.WHITE) -> void:
	kind = p_kind
	tint = p_tint
	custom_minimum_size = Vector2(diameter, diameter)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	resized.connect(queue_redraw)


func _draw() -> void:
	var s := minf(size.x, size.y)
	var o := (size - Vector2(s, s)) * 0.5
	match kind:
		Kind.DICE:
			_dice(o, s)
		Kind.SNAKE:
			_snake(o, s)
		Kind.TROPHY:
			_trophy(o, s)
		Kind.GIFT:
			_gift(o, s)
		Kind.STAR:
			_star(o + Vector2(s, s) * 0.5, s * 0.48, s * 0.2, Color("ffd65a"))
		Kind.GLOBE:
			_globe(o, s)
		Kind.PAUSE:
			for x in [0.28, 0.58]:
				draw_style_box(UIKit.flat_style(tint, int(s * 0.05)), Rect2(o + Vector2(s * x, s * 0.2), Vector2(s * 0.16, s * 0.6)))
		Kind.MENU:
			# Three bars: a menu that does not pause (online matches).
			for y in [0.24, 0.44, 0.64]:
				draw_style_box(UIKit.flat_style(tint, int(s * 0.05)), Rect2(o + Vector2(s * 0.2, s * y), Vector2(s * 0.6, s * 0.12)))
		Kind.HOME:
			_home(o, s)
		Kind.PERSON:
			_person(o + Vector2(s * 0.5, s * 0.5), s * 0.9, Color("ffd65a"))
		Kind.PEOPLE:
			_person(o + Vector2(s * 0.32, s * 0.55), s * 0.62, Color("7fc4ff"))
			_person(o + Vector2(s * 0.68, s * 0.55), s * 0.62, Color("ffd65a"))
			_person(o + Vector2(s * 0.5, s * 0.5), s * 0.74, Color("f5f7ff"))
		Kind.HEART:
			_heart(o, s, Color("f0436a"))
		Kind.PODIUM:
			_podium(o, s)
		Kind.VIDEO:
			_video(o, s)
		Kind.BOLT:
			_bolt(o, s, Color("ffd65a"))
		Kind.CLOSE:
			_close(o, s)
		Kind.COIN_STAR:
			draw_circle(o + Vector2(s, s) * 0.5, s * 0.46, Color("c88a10"))
			draw_circle(o + Vector2(s, s) * 0.5, s * 0.40, Color("ffcf3f"))
			_star(o + Vector2(s, s) * 0.5, s * 0.28, s * 0.12, Color("e0435a"))
		Kind.KEY:
			_key(o, s)
		Kind.SWORDS:
			_swords(o, s)


func _dice(o: Vector2, s: float) -> void:
	var r := Rect2(o + Vector2(s, s) * 0.1, Vector2(s, s) * 0.8)
	draw_style_box(UIKit.flat_style(Color("f5f7ff"), int(s * 0.16), Color("28345f"), maxi(1, int(s * 0.03))), r)
	var pip := s * 0.075
	for p in [Vector2(0.3, 0.3), Vector2(0.7, 0.3), Vector2(0.5, 0.5), Vector2(0.3, 0.7), Vector2(0.7, 0.7)]:
		draw_circle(o + p * s, pip, Color("28345f"))


func _snake(o: Vector2, s: float) -> void:
	var points := PackedVector2Array()
	for i in 13:
		var t := i / 12.0
		points.append(o + Vector2(s * (0.12 + 0.62 * t), s * (0.62 + 0.16 * sin(t * TAU * 1.2))))
	draw_polyline(points, Color("2fbf71"), s * 0.16, true)
	draw_polyline(points, Color("7dffa8"), s * 0.05, true)
	var head := o + Vector2(s * 0.8, s * 0.42)
	draw_line(points[points.size() - 1], head, Color("2fbf71"), s * 0.16, true)
	draw_circle(head, s * 0.13, Color("2fbf71"))
	draw_circle(head + Vector2(s * 0.03, -s * 0.04), s * 0.035, Color.WHITE)
	draw_circle(head + Vector2(s * 0.04, -s * 0.04), s * 0.018, Color("102030"))
	draw_line(head + Vector2(s * 0.12, s * 0.02), head + Vector2(s * 0.2, s * 0.05), Color("e0435a"), maxf(1.0, s * 0.03), true)


func _trophy(o: Vector2, s: float) -> void:
	var gold := Color("ffcf3f")
	var dark := Color("c88a10")
	for side in [-1.0, 1.0]:
		draw_arc(o + Vector2(s * (0.5 + 0.26 * side), s * 0.34), s * 0.11, 0.0, TAU, 20, dark, maxf(1.5, s * 0.05), true)
	draw_colored_polygon(PackedVector2Array([o + Vector2(s * 0.24, s * 0.16), o + Vector2(s * 0.76, s * 0.16), o + Vector2(s * 0.68, s * 0.46), o + Vector2(s * 0.56, s * 0.58), o + Vector2(s * 0.44, s * 0.58), o + Vector2(s * 0.32, s * 0.46)]), gold)
	draw_rect(Rect2(o + Vector2(s * 0.45, s * 0.56), Vector2(s * 0.1, s * 0.16)), dark)
	draw_style_box(UIKit.flat_style(dark, int(s * 0.04)), Rect2(o + Vector2(s * 0.3, s * 0.72), Vector2(s * 0.4, s * 0.12)))
	draw_circle(o + Vector2(s * 0.42, s * 0.28), s * 0.04, Color("fff3a6"))


func _gift(o: Vector2, s: float) -> void:
	var box := Color("e0435a")
	var ribbon := Color("ffd65a")
	draw_style_box(UIKit.flat_style(box, int(s * 0.05)), Rect2(o + Vector2(s * 0.16, s * 0.42), Vector2(s * 0.68, s * 0.46)))
	draw_style_box(UIKit.flat_style(box.lightened(0.15), int(s * 0.05)), Rect2(o + Vector2(s * 0.12, s * 0.3), Vector2(s * 0.76, s * 0.16)))
	draw_rect(Rect2(o + Vector2(s * 0.44, s * 0.3), Vector2(s * 0.12, s * 0.58)), ribbon)
	for side in [-1.0, 1.0]:
		draw_arc(o + Vector2(s * (0.5 + 0.12 * side), s * 0.2), s * 0.1, 0.0, TAU, 20, ribbon, maxf(1.5, s * 0.05), true)


func _star(c: Vector2, outer: float, inner: float, color: Color) -> void:
	var points := PackedVector2Array()
	for i in 10:
		var angle := -PI / 2.0 + i * PI / 5.0
		points.append(c + Vector2.from_angle(angle) * (outer if i % 2 == 0 else inner))
	draw_colored_polygon(points, color)
	var spark := Color("fff3a6")
	draw_circle(c + Vector2(-outer * 0.15, -outer * 0.1), outer * 0.1, spark)


func _globe(o: Vector2, s: float) -> void:
	var c := o + Vector2(s, s) * 0.5
	var r := s * 0.4
	var w := maxf(1.5, s * 0.05)
	draw_circle(c, r, Color("2e86de"))
	draw_arc(c, r, 0.0, TAU, 32, tint, w, true)
	draw_line(c + Vector2(-r, 0), c + Vector2(r, 0), tint, w, true)
	draw_line(c + Vector2(0, -r), c + Vector2(0, r), tint, w, true)
	var points := PackedVector2Array()
	for i in 25:
		var a := -PI / 2.0 + PI * i / 24.0
		points.append(c + Vector2(cos(a) * r * 0.45, sin(a) * r))
	draw_polyline(points, tint, w, true)
	for y in [-0.5, 0.5]:
		var half := r * sqrt(1.0 - y * y)
		draw_line(c + Vector2(-half, r * y), c + Vector2(half, r * y), tint, w * 0.8, true)


func _home(o: Vector2, s: float) -> void:
	var roof := Color("ffb547")
	var wall := Color("f5f7ff")
	draw_style_box(UIKit.flat_style(wall, int(s * 0.06)), Rect2(o + Vector2(s * 0.22, s * 0.44), Vector2(s * 0.56, s * 0.42)))
	draw_colored_polygon(PackedVector2Array([o + Vector2(s * 0.08, s * 0.5), o + Vector2(s * 0.5, s * 0.12), o + Vector2(s * 0.92, s * 0.5), o + Vector2(s * 0.8, s * 0.56), o + Vector2(s * 0.5, s * 0.3), o + Vector2(s * 0.2, s * 0.56)]), roof)
	draw_style_box(UIKit.flat_style(Color("3b5bb0"), int(s * 0.04)), Rect2(o + Vector2(s * 0.42, s * 0.6), Vector2(s * 0.16, s * 0.26)))


## A head and shoulders, centred on c and about w wide.
func _person(c: Vector2, w: float, color: Color) -> void:
	var outline := Color(0.05, 0.08, 0.2, 0.55)
	var body := Rect2(c + Vector2(-w * 0.34, w * 0.02), Vector2(w * 0.68, w * 0.42))
	draw_style_box(UIKit.flat_style(outline, int(w * 0.24)), body.grow(maxf(1.0, w * 0.03)))
	draw_style_box(UIKit.flat_style(color, int(w * 0.22)), body)
	draw_circle(c + Vector2(0, -w * 0.18), w * 0.2 + maxf(1.0, w * 0.03), outline)
	draw_circle(c + Vector2(0, -w * 0.18), w * 0.2, color)


func _heart(o: Vector2, s: float, color: Color) -> void:
	var points := PackedVector2Array()
	for i in 41:
		var t := TAU * i / 40.0
		var x := 16.0 * pow(sin(t), 3)
		var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		points.append(o + Vector2(s * 0.5 + x * s * 0.026, s * 0.48 - y * s * 0.026))
	draw_colored_polygon(points, color)
	draw_circle(o + Vector2(s * 0.35, s * 0.34), s * 0.06, Color(1, 1, 1, 0.55))


func _podium(o: Vector2, s: float) -> void:
	var steps := [[0.08, 0.5, Color("c9d3ea")], [0.36, 0.3, Color("ffcf3f")], [0.64, 0.6, Color("e09a5a")]]
	for step in steps:
		draw_style_box(UIKit.flat_style(step[2], int(s * 0.04)), Rect2(o + Vector2(s * step[0], s * step[1]), Vector2(s * 0.28, s * (0.88 - step[1]))))
	_star(o + Vector2(s * 0.5, s * 0.16), s * 0.13, s * 0.055, Color("ffd65a"))


func _video(o: Vector2, s: float) -> void:
	var r := Rect2(o + Vector2(s * 0.08, s * 0.2), Vector2(s * 0.84, s * 0.6))
	draw_style_box(UIKit.flat_style(Color("f5a823"), int(s * 0.1), Color("8a4b06"), maxi(1, int(s * 0.04))), r)
	var c := r.get_center()
	draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.1, -s * 0.15), c + Vector2(s * 0.16, 0), c + Vector2(-s * 0.1, s * 0.15)]), Color("c23b2e"))


func _bolt(o: Vector2, s: float, color: Color) -> void:
	var points := PackedVector2Array([o + Vector2(s * 0.58, s * 0.06), o + Vector2(s * 0.2, s * 0.56), o + Vector2(s * 0.46, s * 0.56), o + Vector2(s * 0.38, s * 0.94), o + Vector2(s * 0.8, s * 0.4), o + Vector2(s * 0.54, s * 0.4)])
	draw_colored_polygon(points, color)


func _close(o: Vector2, s: float) -> void:
	var w := maxf(2.0, s * 0.14)
	draw_line(o + Vector2(s * 0.26, s * 0.26), o + Vector2(s * 0.74, s * 0.74), tint, w, true)
	draw_line(o + Vector2(s * 0.74, s * 0.26), o + Vector2(s * 0.26, s * 0.74), tint, w, true)


## Two crossed swords with gold guards.
func _swords(o: Vector2, s: float) -> void:
	for flip in [1.0, -1.0]:
		var at := func(x: float, y: float) -> Vector2: return o + Vector2(s * (0.5 + (x - 0.5) * flip), s * y)
		draw_line(at.call(0.3, 0.72), at.call(0.84, 0.14), Color("28345f"), maxf(3.0, s * 0.17), true)
		draw_line(at.call(0.3, 0.72), at.call(0.83, 0.15), Color("e9f0ff"), maxf(2.0, s * 0.1), true)
		draw_line(at.call(0.18, 0.62), at.call(0.4, 0.84), Color("ffcf3f"), maxf(2.0, s * 0.09), true)
		draw_line(at.call(0.28, 0.74), at.call(0.14, 0.89), Color("e0435a"), maxf(2.0, s * 0.11), true)


func _key(o: Vector2, s: float) -> void:
	var gold := Color("ffcf3f")
	draw_arc(o + Vector2(s * 0.32, s * 0.4), s * 0.17, 0.0, TAU, 24, gold, maxf(2.0, s * 0.09), true)
	draw_line(o + Vector2(s * 0.46, s * 0.5), o + Vector2(s * 0.86, s * 0.8), gold, maxf(2.0, s * 0.09), true)
	draw_line(o + Vector2(s * 0.7, s * 0.68), o + Vector2(s * 0.62, s * 0.8), gold, maxf(2.0, s * 0.08), true)
