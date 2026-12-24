class_name EmoteIcon
extends Control
## Quick reaction pictures for online chat, drawn in code like GameIcon: the
## game's font and the web version have no emoji, which would show as boxes.
## The ids match the server's list (server/src/chat.js).

const IDS: Array[String] = ["laugh", "love", "wow", "cry", "angry", "cool", "heart", "fire", "star", "thumbs_up"]
## Plain-text name of each reaction (accessibility and chat log).
const NAMES := {
	"laugh": "Laughing", "love": "Love it", "wow": "Wow", "cry": "Sad", "angry": "Angry",
	"cool": "Cool", "heart": "Heart", "fire": "On fire", "star": "Star", "thumbs_up": "Thumbs up",
}

const FACE := Color("ffcc3d")
const FACE_EDGE := Color("e09b12")
const INK := Color("5b3a12")

var emote: String = "laugh"


func _init(p_emote: String = "laugh", diameter: float = 44.0) -> void:
	emote = p_emote
	custom_minimum_size = Vector2(diameter, diameter)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip_text = str(NAMES.get(emote, ""))


func _ready() -> void:
	resized.connect(queue_redraw)


func _draw() -> void:
	var s := minf(size.x, size.y)
	var o := (size - Vector2(s, s)) * 0.5
	var c := o + Vector2(s, s) * 0.5
	match emote:
		"heart":
			_heart(c + Vector2(0, s * 0.04), s * 0.44, Color("ff4d6d"))
		"fire":
			_fire(o, s)
		"star":
			_star(c, s * 0.48, s * 0.21, Color("ffd65a"), Color("e8a516"))
		"thumbs_up":
			_thumbs_up(o, s)
		_:
			_face(c, s)


func _face(c: Vector2, s: float) -> void:
	var r := s * 0.46
	draw_circle(c, r, FACE_EDGE)
	draw_circle(c, r * 0.93, FACE)
	var line := maxf(1.5, s * 0.055)
	var eye_l := c + Vector2(-r * 0.36, -r * 0.18)
	var eye_r := c + Vector2(r * 0.36, -r * 0.18)
	match emote:
		"laugh":
			# Squeezed eyes, big open smile and tears of joy.
			_arc_eye(eye_l, r * 0.2, line, true)
			_arc_eye(eye_r, r * 0.2, line, true)
			_smile(c + Vector2(0, r * 0.18), r * 0.5, true)
			draw_circle(c + Vector2(-r * 0.78, r * 0.05), r * 0.14, Color("5ec8ff"))
			draw_circle(c + Vector2(r * 0.78, r * 0.05), r * 0.14, Color("5ec8ff"))
		"love":
			_heart(eye_l, r * 0.26, Color("ff3b5c"))
			_heart(eye_r, r * 0.26, Color("ff3b5c"))
			_smile(c + Vector2(0, r * 0.2), r * 0.42, false)
		"wow":
			draw_circle(eye_l, r * 0.11, INK)
			draw_circle(eye_r, r * 0.11, INK)
			draw_circle(c + Vector2(0, r * 0.38), r * 0.2, INK)
			draw_circle(c + Vector2(0, r * 0.38), r * 0.11, Color("c0392b"))
		"cry":
			draw_line(eye_l + Vector2(-r * 0.16, 0), eye_l + Vector2(r * 0.16, r * 0.06), INK, line, true)
			draw_line(eye_r + Vector2(-r * 0.16, r * 0.06), eye_r + Vector2(r * 0.16, 0), INK, line, true)
			_frown(c + Vector2(0, r * 0.52), r * 0.32, line)
			var tear := PackedVector2Array([eye_l + Vector2(0, r * 0.12), eye_l + Vector2(-r * 0.13, r * 0.42), eye_l + Vector2(r * 0.13, r * 0.42)])
			draw_colored_polygon(tear, Color("5ec8ff"))
			draw_circle(eye_l + Vector2(0, r * 0.44), r * 0.13, Color("5ec8ff"))
		"angry":
			draw_circle(c, r * 0.93, Color("ff8a3d").lerp(FACE, 0.35))
			draw_line(eye_l + Vector2(-r * 0.2, -r * 0.2), eye_l + Vector2(r * 0.18, -r * 0.04), INK, line * 1.2, true)
			draw_line(eye_r + Vector2(-r * 0.18, -r * 0.04), eye_r + Vector2(r * 0.2, -r * 0.2), INK, line * 1.2, true)
			draw_circle(eye_l + Vector2(0, r * 0.06), r * 0.09, INK)
			draw_circle(eye_r + Vector2(0, r * 0.06), r * 0.09, INK)
			_frown(c + Vector2(0, r * 0.55), r * 0.34, line)
		"cool":
			# Sunglasses and a confident smile.
			var lens := Color("22263f")
			draw_style_box(UIKit.flat_style(lens, int(r * 0.16)), Rect2(eye_l - Vector2(r * 0.3, r * 0.16), Vector2(r * 0.6, r * 0.36)))
			draw_style_box(UIKit.flat_style(lens, int(r * 0.16)), Rect2(eye_r - Vector2(r * 0.3, r * 0.16), Vector2(r * 0.6, r * 0.36)))
			draw_line(eye_l + Vector2(r * 0.25, -r * 0.08), eye_r + Vector2(-r * 0.25, -r * 0.08), lens, line, true)
			draw_line(eye_l + Vector2(-r * 0.12, -r * 0.08), eye_l + Vector2(r * 0.02, -r * 0.08), Color(1, 1, 1, 0.5), line * 0.6, true)
			_smile(c + Vector2(r * 0.05, r * 0.32), r * 0.36, false)


func _arc_eye(at: Vector2, w: float, line: float, closed_happy: bool) -> void:
	var pts := PackedVector2Array()
	for i in 7:
		var t := i / 6.0
		var y := -sin(t * PI) * w * 0.7 if closed_happy else sin(t * PI) * w * 0.7
		pts.append(at + Vector2(lerpf(-w, w, t), y))
	draw_polyline(pts, INK, line, true)


func _smile(at: Vector2, w: float, open: bool) -> void:
	var pts := PackedVector2Array()
	for i in 13:
		var t := i / 12.0
		pts.append(at + Vector2(lerpf(-w, w, t), sin(t * PI) * w * 0.7))
	if open:
		pts.append(at + Vector2(-w, 0))
		draw_colored_polygon(pts, INK)
		draw_circle(at + Vector2(0, w * 0.5), w * 0.3, Color("ff6b7a"))
	else:
		draw_polyline(pts, INK, maxf(1.5, w * 0.16), true)


func _frown(at: Vector2, w: float, line: float) -> void:
	var pts := PackedVector2Array()
	for i in 11:
		var t := i / 10.0
		pts.append(at + Vector2(lerpf(-w, w, t), -sin(t * PI) * w * 0.5))
	draw_polyline(pts, INK, line, true)


func _heart(c: Vector2, r: float, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 40:
		var t := i / 40.0 * TAU
		var x := 16.0 * pow(sin(t), 3)
		var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		pts.append(c + Vector2(x, -y) * (r / 17.0))
	draw_colored_polygon(pts, color)
	draw_circle(c + Vector2(-r * 0.42, -r * 0.35), r * 0.16, Color(1, 1, 1, 0.45))


func _fire(o: Vector2, s: float) -> void:
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	for i in 25:
		var t := i / 24.0 * TAU
		# A teardrop pointing up, with a flicker on the left.
		var x := sin(t) * 0.34
		var y := -cos(t) * 0.42 + 0.06
		if y < 0.0:
			x *= (y + 0.42) / 0.5
		outer.append(o + Vector2(0.5 + x, 0.52 + y) * s)
		inner.append(o + Vector2(0.5 + x * 0.55, 0.64 + y * 0.55) * s)
	draw_colored_polygon(outer, Color("ff6a1f"))
	draw_colored_polygon(inner, Color("ffd34d"))


func _star(c: Vector2, outer: float, inner: float, color: Color, edge: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + i * PI / 5.0
		pts.append(c + Vector2(cos(a), sin(a)) * (outer if i % 2 == 0 else inner))
	draw_colored_polygon(pts, color)
	pts.append(pts[0])
	draw_polyline(pts, edge, maxf(1.5, outer * 0.08), true)


func _thumbs_up(o: Vector2, s: float) -> void:
	var skin := Color("ffc85a")
	var edge := Color("d98f1c")
	var cuff := Color("4f6bff")
	# Sleeve, fist and thumb.
	draw_style_box(UIKit.flat_style(cuff, int(s * 0.05)), Rect2(o + Vector2(s * 0.1, s * 0.46), Vector2(s * 0.2, s * 0.44)))
	draw_style_box(UIKit.flat_style(skin, int(s * 0.12), edge, maxi(1, int(s * 0.03))), Rect2(o + Vector2(s * 0.28, s * 0.44), Vector2(s * 0.52, s * 0.46)))
	draw_style_box(UIKit.flat_style(skin, int(s * 0.1), edge, maxi(1, int(s * 0.03))), Rect2(o + Vector2(s * 0.34, s * 0.08), Vector2(s * 0.2, s * 0.46)))
	for i in 3:
		var y := s * (0.56 + 0.11 * i)
		draw_line(o + Vector2(s * 0.56, y), o + Vector2(s * 0.78, y), edge, maxf(1.0, s * 0.025), true)
