class_name SixBoardView
extends BoardView
## The board for five and six players: six arms around a hexagon (see SixBoardLayout),
## in the same colours and materials as the square board.


func board_units() -> Vector2:
	return SixBoardLayout.SIZE


func arms() -> int:
	return SixBoardLayout.ARMS


## Your yard goes to the bottom, in the middle.
func turns_to_you(seat: int) -> int:
	return posmod(4 - seat, SixBoardLayout.ARMS)


func grid_to_local(point: Vector2) -> Vector2:
	var turned := (point - SixBoardLayout.CENTRE).rotated(_turn_angle()) + SixBoardLayout.CENTRE
	return board_origin() + turned * cell_size()


## The four pawns stand in a square that stays upright however the board is turned.
func _slot_point(seat: int, pawn: int) -> Vector2:
	return SixBoardLayout.yard_centre(seat) + (SixBoardLayout.SLOT_OFFSETS[pawn] as Vector2).rotated(-_turn_angle())


func _progress_point(seat: int, progress: int) -> Vector2:
	return SixBoardLayout.progress_point(seat, progress)


func _turn_angle() -> float:
	return TAU * view_turns / SixBoardLayout.ARMS


func _shape_to_local(points: PackedVector2Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for p in points:
		result.append(grid_to_local(p))
	return result


# --- Drawing ------------------------------------------------------------

func _paint(canvas: CanvasItem) -> void:
	_canvas = canvas
	var cs := cell_size()
	if cs <= 0.0:
		return
	_draw_frame(cs)
	for seat in SixBoardLayout.ARMS:
		_draw_yard(seat, cs)
	for i in BoardLayout.track_length(SixBoardLayout.ARMS):
		_draw_track_square(i, cs)
	for seat in SixBoardLayout.ARMS:
		for i in BoardLayout.HOME_COLUMN_LENGTH:
			_draw_square(SixBoardLayout.home_column_point(seat, i), seat, _seat_color(seat).lightened(0.2), cs)
		var entry := grid_to_local(SixBoardLayout.track_point(BoardLayout.home_entry_index(seat, SixBoardLayout.ARMS)))
		var first := grid_to_local(SixBoardLayout.home_column_point(seat, 0))
		_draw_arrow(entry, first - entry, cs * 0.3, _seat_color(seat))
	_draw_middle(cs)


## Soft shadow, gold rim and the dark plate the squares lie on.
func _draw_frame(cs: float) -> void:
	for i in 4:
		var shadow := _shape_to_local(SixBoardLayout.outline(0.5 - i * 0.07))
		for k in shadow.size():
			shadow[k] += Vector2(0.0, cs * 0.22)
		_canvas.draw_colored_polygon(shadow, Color(0.0, 0.0, 0.0, 0.16))
	_canvas.draw_colored_polygon(_shape_to_local(SixBoardLayout.outline(0.27)), Color("07101f"))
	_canvas.draw_colored_polygon(_shape_to_local(SixBoardLayout.outline(0.22)), Color("b88a3b"))
	_outline(SixBoardLayout.outline(0.24), Color("fff0bd"), maxf(1.0, cs * 0.05))
	_canvas.draw_colored_polygon(_shape_to_local(SixBoardLayout.outline(0.02)), Color("101c30"))


func _outline(points: PackedVector2Array, color: Color, width: float) -> void:
	var line := _shape_to_local(points)
	line.append(line[0])
	_canvas.draw_polyline(line, color, width, true)


func _draw_yard(seat: int, cs: float) -> void:
	var color := _seat_color(seat)
	var shape := SixBoardLayout.yard_shape(seat)
	_canvas.draw_colored_polygon(_shape_to_local(shape), color.darkened(0.2))
	_outline(shape, Color("e4c47d"), maxf(1.0, cs * 0.05))
	var middle := grid_to_local(SixBoardLayout.yard_centre(seat))
	var r := cs * SixBoardLayout.YARD_RADIUS
	_canvas.draw_circle(middle + Vector2(0, cs * 0.06), r, Color(0.015, 0.025, 0.05, 0.35))
	_canvas.draw_circle(middle, r, Color("f5f0e4"))
	_canvas.draw_arc(middle, r, 0.0, TAU, 64, Color("a98549"), maxf(1.0, cs * 0.05), true)
	for pawn in BoardLayout.PAWNS_PER_PLAYER:
		var centre := grid_to_local(_slot_point(seat, pawn))
		_canvas.draw_circle(centre + Vector2(0, cs * 0.05), cs * 0.56, Color(0.015, 0.025, 0.05, 0.3))
		_canvas.draw_circle(centre, cs * 0.53, Color("e5e0d5"))
		_canvas.draw_arc(centre, cs * 0.53, PI, TAU, 32, Color("fff7df"), maxf(1.5, cs * 0.06), true)
		_canvas.draw_arc(centre, cs * 0.53, 0.0, PI, 32, Color("927344"), maxf(1.5, cs * 0.05), true)


func _draw_track_square(index: int, cs: float) -> void:
	var point := SixBoardLayout.track_point(index)
	var owner_seat := index / BoardLayout.SEGMENT_LENGTH if index % BoardLayout.SEGMENT_LENGTH == 0 else -1
	var fill := Color("f0eee7") if owner_seat < 0 else _seat_color(owner_seat).lightened(0.25)
	_draw_square(point, SixBoardLayout.track_arm(index), fill, cs)
	if BoardLayout.is_safe_index(index):
		_draw_star(grid_to_local(point), cs * 0.34, Color("a9823f") if owner_seat < 0 else Color("fff4d5"))


## One square, turned with its arm.
func _draw_square(point: Vector2, arm: int, fill: Color, cs: float) -> void:
	# A square looks the same after a quarter turn: use the turn nearest to upright,
	# so its light edge stays on top.
	var angle := SixBoardLayout.arm_angle(arm) + _turn_angle()
	angle -= roundf(angle / (PI * 0.5)) * PI * 0.5
	_canvas.draw_set_transform(grid_to_local(point), angle)
	_draw_luxury_cell(Rect2(Vector2(-0.5, -0.5) * cs, Vector2(cs, cs)), fill, cs)
	_canvas.draw_set_transform(Vector2.ZERO)


func _draw_middle(cs: float) -> void:
	for seat in SixBoardLayout.ARMS:
		var shape := SixBoardLayout.centre_triangle(seat)
		_canvas.draw_colored_polygon(_shape_to_local(shape), _seat_color(seat).darkened(0.08))
		_outline(shape, Color("f8e3b0"), maxf(1.0, cs * 0.04))
	var middle := grid_to_local(SixBoardLayout.CENTRE)
	_canvas.draw_arc(middle, cs * 0.8, 0.0, TAU, 48, Color("fff0c5"), maxf(1.0, cs * 0.035), true)
	_canvas.draw_circle(middle, cs * 0.13, Color("e6c47b"))
	_canvas.draw_circle(middle, cs * 0.065, Color("fff4d6"))
