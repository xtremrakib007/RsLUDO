class_name PlayTileArt
extends Control
## The picture on a play tile: a small Ludo board seen at an angle, with pawns and
## dice on it and either a big gold number ("2", "4") or an icon above it. Drawn in code.

var number: String = ""
var seats: Array = []
var dice: int = 0
var icon_kind: int = -1
var _number_label: Label
var _icon: GameIcon


func _init(p_number: String = "", p_seats: Array = [0, 2], p_dice: int = 0, p_icon_kind: int = -1) -> void:
	number = p_number
	seats = p_seats
	dice = p_dice
	icon_kind = p_icon_kind
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(120, 110)


func _ready() -> void:
	if not number.is_empty():
		_number_label = UIKit.title(number, 64, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
		_number_label.add_theme_color_override("font_outline_color", Color("6b3a05"))
		_number_label.add_theme_color_override("font_shadow_color", Color(0.1, 0.03, 0.0, 0.55))
		_number_label.add_theme_constant_override("shadow_offset_y", 5)
		_number_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_number_label)
	elif icon_kind >= 0:
		_icon = GameIcon.new(icon_kind, 48)
		add_child(_icon)
	resized.connect(_place)
	_place()


func _place() -> void:
	if size.y <= 0.0:
		return
	if _number_label != null:
		var font_size := int(size.y * 0.5)
		_number_label.add_theme_font_size_override("font_size", font_size)
		_number_label.add_theme_constant_override("outline_size", maxi(4, int(font_size * 0.12)))
		_number_label.size = Vector2(size.x, font_size * 1.2)
		_number_label.position = Vector2(0, -size.y * 0.12)
		_number_label.pivot_offset = _number_label.size * 0.5
	if _icon != null:
		var side := size.y * 0.42
		_icon.size = Vector2(side, side)
		_icon.position = Vector2((size.x - side) * 0.5, size.y * 0.02)
		_icon.pivot_offset = _icon.size * 0.5
	queue_redraw()


## The number or icon above the board, for a gentle breathing effect.
func top_item() -> Control:
	return _number_label if _number_label != null else _icon


func _draw() -> void:
	var w := minf(size.x, size.y * 1.5)
	var a := w * 0.40
	var b := a * 0.44
	var c := Vector2(size.x * 0.5, size.y - b - size.y * 0.10)
	var top := c + Vector2(0, -b)
	var right := c + Vector2(a, 0)
	var bottom := c + Vector2(0, b)
	var left := c + Vector2(-a, 0)
	var depth := b * 0.22
	if seats.max() >= BoardLayout.SEAT_COUNT:
		_draw_six(c, a, depth)
		return
	# Soft shadow, then the board's edge, then its face.
	draw_colored_polygon(_diamond(c + Vector2(0, depth * 2.2), a * 1.04, b * 1.04), Color(0.02, 0.03, 0.1, 0.35))
	draw_colored_polygon(PackedVector2Array([left, bottom, right, right + Vector2(0, depth), bottom + Vector2(0, depth), left + Vector2(0, depth)]), Color("b9ad8f"))
	draw_colored_polygon(PackedVector2Array([top, right, bottom, left]), Palette.BOARD_BG)
	# The four coloured yards and their white centres.
	var yards := [Vector2(0.0, 0.0), Vector2(0.62, 0.0), Vector2(0.62, 0.62), Vector2(0.0, 0.62)]
	for seat in 4:
		var y0: Vector2 = yards[seat]
		draw_colored_polygon(_quad(top, right, left, y0, 0.38), Palette.seat_color(seat))
		draw_colored_polygon(_quad(top, right, left, y0 + Vector2(0.09, 0.09), 0.2), Color(1, 1, 1, 0.9))
	# The centre triangles.
	var m := _iso(top, right, left, Vector2(0.5, 0.5))
	var corners := [Vector2(0.38, 0.38), Vector2(0.62, 0.38), Vector2(0.62, 0.62), Vector2(0.38, 0.62)]
	for i in 4:
		var p1 := _iso(top, right, left, corners[i])
		var p2 := _iso(top, right, left, corners[(i + 1) % 4])
		draw_colored_polygon(PackedVector2Array([m, p1, p2]), Palette.seat_color([1, 2, 3, 0][i]))
	# Pawns on the board, back to front.
	var spots := {0: Vector2(0.24, 0.62), 1: Vector2(0.2, 0.22), 2: Vector2(0.72, 0.38), 3: Vector2(0.62, 0.78)}
	var placed: Array = []
	for seat in seats:
		placed.append([seat, _iso(top, right, left, spots.get(int(seat), Vector2(0.5, 0.5)))])
	placed.sort_custom(func(x: Array, y: Array) -> bool: return (x[1] as Vector2).y < (y[1] as Vector2).y)
	for item in placed:
		_pawn(item[1], a * 0.16, Palette.seat_color(int(item[0])))
	# Dice resting in front.
	for i in dice:
		var side := a * 0.30
		var at := bottom + Vector2((i - (dice - 1) * 0.5) * side * 1.35, -side * 0.85)
		_die(Rect2(at - Vector2(side, side) * 0.5, Vector2(side, side)), [5, 6, 3][i % 3])


## The six-armed board: a tilted hexagon with six coloured yards.
func _draw_six(c: Vector2, a: float, depth: float) -> void:
	var tilt := Vector2(1.0, 0.5)
	var rim := func(shift: Vector2, reach: float, turn: float) -> PackedVector2Array:
		var points := PackedVector2Array()
		for i in 6:
			points.append(c + shift + Vector2.from_angle(turn + TAU * i / 6.0) * reach * tilt)
		return points
	var r := a * 0.9
	draw_colored_polygon(rim.call(Vector2(0, depth * 2.2), r * 1.04, PI / 6.0), Color(0.02, 0.03, 0.1, 0.35))
	draw_colored_polygon(rim.call(Vector2(0, depth), r, PI / 6.0), Color("b9ad8f"))
	draw_colored_polygon(rim.call(Vector2.ZERO, r, PI / 6.0), Palette.BOARD_BG)
	var placed: Array = []
	for seat in 6:
		var yard := c + Vector2.from_angle(SixBoardLayout.yard_angle(seat)) * r * 0.66 * tilt
		draw_set_transform(yard, 0.0, tilt)
		draw_circle(Vector2.ZERO, r * 0.25, Palette.seat_color(seat))
		draw_circle(Vector2.ZERO, r * 0.14, Color(1, 1, 1, 0.9))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		var arm := SixBoardLayout.arm_angle(seat)
		draw_colored_polygon(PackedVector2Array([c, c + Vector2.from_angle(arm - PI / 6.0) * r * 0.26 * tilt, c + Vector2.from_angle(arm + PI / 6.0) * r * 0.26 * tilt]), Palette.seat_color(seat))
		if seat in seats:
			placed.append([seat, yard])
	placed.sort_custom(func(x: Array, y: Array) -> bool: return (x[1] as Vector2).y < (y[1] as Vector2).y)
	for item in placed:
		_pawn(item[1], a * 0.13, Palette.seat_color(int(item[0])))


func _diamond(c: Vector2, a: float, b: float) -> PackedVector2Array:
	return PackedVector2Array([c + Vector2(0, -b), c + Vector2(a, 0), c + Vector2(0, b), c + Vector2(-a, 0)])


## A point on the board face from its flat (u, v) position, both 0..1.
func _iso(top: Vector2, right: Vector2, left: Vector2, uv: Vector2) -> Vector2:
	return top + (right - top) * uv.x + (left - top) * uv.y


func _quad(top: Vector2, right: Vector2, left: Vector2, at: Vector2, side: float) -> PackedVector2Array:
	return PackedVector2Array([_iso(top, right, left, at), _iso(top, right, left, at + Vector2(side, 0)), _iso(top, right, left, at + Vector2(side, side)), _iso(top, right, left, at + Vector2(0, side))])


func _pawn(foot: Vector2, r: float, color: Color) -> void:
	draw_set_transform(foot + Vector2(0, r * 0.15), 0.0, Vector2(1.0, 0.45))
	draw_circle(Vector2.ZERO, r * 1.15, Color(0, 0, 0, 0.28))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var dark := color.darkened(0.35)
	draw_colored_polygon(PackedVector2Array([foot + Vector2(-r, 0), foot + Vector2(-r * 0.45, -r * 1.7), foot + Vector2(r * 0.45, -r * 1.7), foot + Vector2(r, 0)]), color)
	draw_set_transform(foot, 0.0, Vector2(1.0, 0.42))
	draw_circle(Vector2.ZERO, r, dark)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var head := foot + Vector2(0, -r * 2.05)
	draw_circle(head, r * 0.62, dark)
	draw_circle(head + Vector2(0, -r * 0.04), r * 0.56, color.lightened(0.08))
	draw_circle(head + Vector2(-r * 0.2, -r * 0.22), r * 0.16, Color(1, 1, 1, 0.75))


func _die(r: Rect2, value: int) -> void:
	var radius := int(r.size.x * 0.22)
	draw_style_box(UIKit.flat_style(Color(0, 0, 0, 0.3), radius), Rect2(r.position + Vector2(0, r.size.y * 0.08), r.size))
	draw_style_box(UIKit.flat_style(Color("f5f7ff"), radius, Color("c9d0e6"), maxi(1, int(r.size.x * 0.05))), r)
	var pips := {3: [Vector2(0.27, 0.27), Vector2(0.5, 0.5), Vector2(0.73, 0.73)],
		5: [Vector2(0.27, 0.27), Vector2(0.73, 0.27), Vector2(0.5, 0.5), Vector2(0.27, 0.73), Vector2(0.73, 0.73)],
		6: [Vector2(0.27, 0.24), Vector2(0.27, 0.5), Vector2(0.27, 0.76), Vector2(0.73, 0.24), Vector2(0.73, 0.5), Vector2(0.73, 0.76)]}
	for p in pips[value]:
		draw_circle(r.position + (p as Vector2) * r.size, r.size.x * 0.085, Color("28345f"))
