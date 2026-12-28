class_name BoardSwatch
extends Control
## A tiny Ludo board in a theme's colours, for the shop.

var theme_id := "classic"


func _init(p_theme_id: String = "classic", side: float = 96.0) -> void:
	theme_id = p_theme_id
	custom_minimum_size = Vector2(side, side)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var look := BoardTheme.colors(theme_id)
	var side := minf(size.x, size.y)
	var at := (size - Vector2(side, side)) * 0.5
	draw_style_box(UIKit.flat_style(look.frame, int(side * 0.1), look.rim, maxf(2.0, side * 0.035)), Rect2(at, Vector2(side, side)))
	var inner := Rect2(at, Vector2(side, side)).grow(-side * 0.07)
	draw_rect(inner, look.tile)
	var cell := inner.size.x / 15.0
	# The track: three squares wide, a cross between the four yards.
	for i in 16:
		var line := Color(look.tile_edge, 0.8)
		if i in [6, 7, 8, 9]:
			draw_line(inner.position + Vector2(i * cell, 0), inner.position + Vector2(i * cell, inner.size.y), line, 1.0)
			draw_line(inner.position + Vector2(0, i * cell), inner.position + Vector2(inner.size.x, i * cell), line, 1.0)
		elif i < 6 or i > 9:
			draw_line(inner.position + Vector2(6 * cell, i * cell), inner.position + Vector2(9 * cell, i * cell), line, 1.0)
			draw_line(inner.position + Vector2(i * cell, 6 * cell), inner.position + Vector2(i * cell, 9 * cell), line, 1.0)
	for seat in BoardLayout.SEAT_COUNT:
		var color := Palette.seat_color(seat)
		var base := BoardLayout.base_rect(seat)
		var yard := Rect2(inner.position + Vector2(base.position) * cell, Vector2(base.size) * cell)
		draw_rect(yard, color.darkened(0.2))
		var well := yard.grow(-cell * 1.1)
		draw_rect(well, look.well)
		BoardTheme.draw_ornament(self, look, well.get_center(), cell * 1.5)
		var points := PackedVector2Array()
		for p in BoardLayout.centre_triangle(seat):
			points.append(inner.position + p * cell)
		draw_colored_polygon(points, color)
