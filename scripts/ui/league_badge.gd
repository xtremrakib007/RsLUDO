class_name LeagueBadge
extends Control
## A league's shield: its colour with a lighter rim and a star.

var color: Color


func _init(p_color: Color = Color.WHITE, side: float = 64.0) -> void:
	color = p_color
	custom_minimum_size = Vector2(side, side)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var s := minf(size.x, size.y)
	var o := (size - Vector2(s, s)) * 0.5
	_shield(o, s, 1.0, color.darkened(0.45))
	_shield(o, s, 0.9, color.lightened(0.35))
	_shield(o, s, 0.78, color.darkened(0.12))
	var star := PackedVector2Array()
	for i in 10:
		var r := s * (0.23 if i % 2 == 0 else 0.1)
		star.append(o + Vector2(s * 0.5, s * 0.47) + Vector2.from_angle(-PI / 2.0 + TAU * i / 10.0) * r)
	draw_colored_polygon(star, Color.WHITE)


func _shield(o: Vector2, s: float, scale_by: float, fill: Color) -> void:
	var points := PackedVector2Array()
	for p in [Vector2(0.5, 0.02), Vector2(0.9, 0.14), Vector2(0.9, 0.5), Vector2(0.78, 0.76), Vector2(0.5, 0.98), Vector2(0.22, 0.76), Vector2(0.1, 0.5), Vector2(0.1, 0.14)]:
		points.append(o + (Vector2(0.5, 0.5) + (p - Vector2(0.5, 0.5)) * scale_by) * s)
	draw_colored_polygon(points, fill)
