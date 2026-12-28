class_name BoardView
extends Control
## Draws the Ludo board and its pawns, plays move animations and reports taps on
## movable pawns. Pure presentation: positions come from MatchState and moves
## come from rules events; the board never decides anything itself.
## The board is centred inside this control. This is the square board with four arms;
## SixBoardView draws the one for five and six players.

signal pawn_tapped(seat: int, pawn: int)

const HOP_TIME := 0.15
const RETURN_TIME := 0.45
## A pawn's radius, in squares.
const PAWN_RADIUS := 0.52

var active_seats: Array[int] = [0, 1, 2, 3]
## Vector2i(seat, pawn) -> PawnToken
var _pawns: Dictionary = {}
var _state: MatchState = null
## seat -> how that player's pawns look (see Rewards.TOKENS).
var looks: Dictionary = {}
## The colours the board is drawn with (see BoardTheme).
var _look: Dictionary = BoardTheme.CLASSIC
var _selectable: Array[Vector2i] = []
## Quarter turns (clockwise) the board is shown with. Online, the board turns so
## your own colour sits at the bottom left; the rules never see this.
var view_turns: int = 0
## The board itself, drawn once and reused; only the pawns move.
var _picture: StillPicture
## Pictures of standing pawns, one per colour.
var _pawn_pictures: PawnPictures
## Where _paint draws.
var _canvas: CanvasItem


func _init() -> void:
	_picture = StillPicture.new(_paint)
	_picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_picture)
	_pawn_pictures = PawnPictures.new()
	_pawn_pictures.changed = _redraw_pawns
	add_child(_pawn_pictures)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_on_resized)
	_rebuild_pawns()
	_on_resized()


## Choose which seats are playing. Unused bases are drawn faded and stay empty.
func setup(seats: Array[int]) -> void:
	active_seats = seats.duplicate()
	if is_inside_tree():
		_rebuild_pawns()
	_picture.refresh()


## Draws the board in one of Rewards.BOARD_THEMES.
func set_theme_look(theme_id: String) -> void:
	_look = BoardTheme.colors(theme_id)
	_picture.refresh()


## The board for this many players: four arms, or six for five and six players.
static func for_count(player_count: int) -> BoardView:
	return SixBoardView.new() if BoardLayout.arms_for(player_count) == BoardLayout.SIX_ARMS else BoardView.new()


# --- Geometry (SixBoardView has its own) ---------------------------------

## The board's width and height in squares.
func board_units() -> Vector2:
	return Vector2(BoardLayout.GRID_SIZE, BoardLayout.GRID_SIZE)


func arms() -> int:
	return BoardLayout.SEAT_COUNT


## The turn that brings `seat` to your side of the screen.
func turns_to_you(seat: int) -> int:
	return turns_to_bottom_left(seat)


func _slot_point(seat: int, pawn: int) -> Vector2:
	return BoardLayout.base_slot_points(seat)[pawn]


func _progress_point(seat: int, progress: int) -> Vector2:
	return BoardLayout.progress_point(seat, progress)


## Turns the board so the colour in `seat` is drawn at the bottom-left corner.
static func turns_to_bottom_left(seat: int) -> int:
	return posmod(3 - seat, 4)


## Shows the board turned clockwise by `turns` arms (quarter turns with four arms).
func set_view_turns(turns: int) -> void:
	view_turns = posmod(turns, arms())
	_layout_pawns()
	_picture.refresh()


func pawn_count() -> int:
	return _pawns.size()


## Where a pawn stands in its base, in this control's coordinates.
func base_position(seat: int, pawn: int) -> Vector2:
	return grid_to_local(_slot_point(seat, pawn)) + _pawn_offset()


func pawn_node(seat: int, pawn: int) -> PawnToken:
	return _pawns.get(Vector2i(seat, pawn))


func cell_size() -> float:
	var units := board_units()
	return minf(size.x / units.x, size.y / units.y)


func board_origin() -> Vector2:
	return (size - board_units() * cell_size()) * 0.5


## Converts a grid point (BoardLayout units) to this control's local position,
## turned by view_turns around the board's centre.
func grid_to_local(point: Vector2) -> Vector2:
	return board_origin() + turned_point(point, view_turns) * cell_size()


## A grid point turned `turns` quarter turns clockwise around the board's centre.
static func turned_point(point: Vector2, turns: int) -> Vector2:
	var half := BoardLayout.GRID_SIZE * 0.5
	var v := point - Vector2(half, half)
	for i in posmod(turns, 4):
		v = Vector2(-v.y, v.x)
	return v + Vector2(half, half)


## A grid rectangle (BoardLayout units) in this control's coordinates.
func grid_rect_to_local(rect: Rect2) -> Rect2:
	var a := grid_to_local(rect.position)
	var b := grid_to_local(rect.end)
	return Rect2(a.min(b), (a - b).abs())


func cell_rect(cell: Vector2i) -> Rect2:
	return grid_rect_to_local(Rect2(Vector2(cell), Vector2.ONE))


# --- Pawns --------------------------------------------------------------

## Places every pawn where the match state says, spreading out pawns that share a square.
func sync(state: MatchState) -> void:
	_state = state
	_layout_pawns()


## Marks pawns the current player may move. Taps on them emit pawn_tapped.
func set_selectable(ids: Array[Vector2i]) -> void:
	_selectable = ids.duplicate()
	for id in _pawns:
		var pawn: PawnToken = _pawns[id]
		pawn.highlighted = _selectable.has(id)
		if pawn.highlighted:
			move_child(pawn, get_child_count() - 1)
	mouse_filter = Control.MOUSE_FILTER_IGNORE if _selectable.is_empty() else Control.MOUSE_FILTER_STOP


## Walks a pawn square by square between two progress values (any direction).
func animate_move(seat: int, pawn: int, from: int, to: int) -> void:
	var node := pawn_node(seat, pawn)
	if node == null or from == to:
		return
	if to == MatchState.IN_BASE:
		await animate_to_base(seat, pawn)
		return
	var steps: Array[int] = []
	if from == MatchState.IN_BASE:
		steps.append(0)
	elif to > from:
		for p in range(from + 1, to + 1):
			steps.append(p)
	else:
		for p in range(from - 1, to - 1, -1):
			steps.append(p)
	node.radius = cell_size() * 0.52
	move_child(node, get_child_count() - 1)
	for p in steps:
		AudioManager.play_pawn_step()
		var target := grid_to_local(_progress_point(seat, p)) + _pawn_offset()
		node.next_step(target.x - node.position.x)
		var tween := create_tween()
		tween.tween_property(node, "position", target, HOP_TIME).set_trans(Tween.TRANS_SINE)
		tween.parallel().tween_method(node.set_hop, 0.0, 1.0, HOP_TIME)
		await tween.finished
		AudioManager.play_pawn_land()
		_landing_puff(node.position, seat, p == steps[steps.size() - 1], from == MatchState.IN_BASE)
	node.set_hop(0.0)


## A soft dust ring under the pawn's feet on each hop; a brighter one, with sparks
## in the pawn's colour, where it stops or when it comes out of its base.
func _landing_puff(at: Vector2, seat: int, last: bool, from_base: bool) -> void:
	var cs := cell_size()
	var color := Palette.seat_color(seat)
	var puff := Fx.ring(self, at, Color(1, 1, 1, 0.55) if not last else color.lightened(0.35), cs * (0.42 if not last else 0.6), 0.32 if not last else 0.45, maxf(1.5, cs * 0.06))
	if puff != null:
		puff.scale = Vector2(1.0, 0.45)
	if last or from_base:
		Fx.burst(self, at + Vector2(0, -cs * 0.2), color.lightened(0.2), 8 if not from_base else 14, cs * 0.55, from_base)


## Sends a pawn back to its base slot after a capture.
func animate_to_base(seat: int, pawn: int) -> void:
	var node := pawn_node(seat, pawn)
	if node == null:
		return
	move_child(node, get_child_count() - 1)
	var target := base_position(seat, pawn)
	var tween := create_tween()
	tween.tween_property(node, "position", target, RETURN_TIME).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN_OUT)
	tween.parallel().tween_property(node, "rotation", TAU, RETURN_TIME)
	await tween.finished
	node.rotation = 0.0
	node.radius = cell_size() * 0.52


func _gui_input(event: InputEvent) -> void:
	var press := event as InputEventMouseButton
	if press == null or not press.pressed or press.button_index != MOUSE_BUTTON_LEFT or _selectable.is_empty():
		return
	var best := Vector2i(-1, -1)
	var best_distance := cell_size() * 1.2
	for id in _selectable:
		var node := pawn_node(id.x, id.y)
		if node == null:
			continue
		var distance := node.position.distance_to(press.position)
		if distance < best_distance:
			best_distance = distance
			best = id
	if best.x >= 0:
		accept_event()
		pawn_tapped.emit(best.x, best.y)


func _on_resized() -> void:
	_layout_pawns()
	# The frame and its shadow reach a little outside the board.
	_picture.margin = ceilf(cell_size())
	_picture.refresh()
	_refresh_pawn_pictures()


func _rebuild_pawns() -> void:
	for id in _pawns:
		(_pawns[id] as PawnToken).queue_free()
	_pawns.clear()
	for seat in active_seats:
		for i in BoardLayout.PAWNS_PER_PLAYER:
			var pawn := PawnToken.new()
			pawn.seat = seat
			pawn.look = str(looks.get(seat, "classic"))
			pawn.pictures = _pawn_pictures
			add_child(pawn)
			_pawns[Vector2i(seat, i)] = pawn
	_layout_pawns()
	_refresh_pawn_pictures()


func _refresh_pawn_pictures() -> void:
	var wanted := {}
	for seat in active_seats:
		wanted[seat] = str(looks.get(seat, "classic"))
	_pawn_pictures.refresh(wanted, cell_size() * PAWN_RADIUS)


func _redraw_pawns() -> void:
	for id in _pawns:
		(_pawns[id] as PawnToken).queue_redraw()


func _pawn_offset() -> Vector2:
	return Vector2(0, -cell_size() * 0.12)


func _grid_point_for(seat: int, pawn: int) -> Vector2:
	var p := MatchState.IN_BASE if _state == null else _state.pawn_progress(seat, pawn)
	if p == MatchState.IN_BASE:
		return _slot_point(seat, pawn)
	return _progress_point(seat, p)


func _layout_pawns() -> void:
	var cs := cell_size()
	var groups := {}
	var in_play := BoardLayout.PAWNS_PER_PLAYER if _state == null else _state.pawns_in_play
	for id in _pawns:
		# Quick mode: pawns sitting out are not shown.
		(_pawns[id] as PawnToken).visible = id.y < in_play
		if id.y >= in_play:
			continue
		var point := _grid_point_for(id.x, id.y)
		if not groups.has(point):
			groups[point] = []
		groups[point].append(id)
	for point in groups:
		var members: Array = groups[point]
		var count := members.size()
		for j in count:
			var id: Vector2i = members[j]
			var node := pawn_node(id.x, id.y)
			var offset := Vector2.ZERO
			var radius := cs * PAWN_RADIUS
			if count > 1:
				var angle := TAU * j / count - PI / 2.0
				offset = Vector2(cos(angle), sin(angle)) * cs * 0.26
				radius = cs * 0.42
			node.position = grid_to_local(point) + offset + _pawn_offset()
			node.radius = radius


# --- Drawing ------------------------------------------------------------

func _seat_color(seat: int) -> Color:
	if active_seats.has(seat):
		return Palette.seat_color(seat)
	return Palette.inactive_seat_color(seat, _look.empty)


## Draws the board (not the pawns) on `canvas`. Called by _picture, which keeps the result.
func _paint(canvas: CanvasItem) -> void:
	_canvas = canvas
	var cs := cell_size()
	if cs <= 0.0:
		return
	var origin := board_origin()
	var side := cs * BoardLayout.GRID_SIZE
	var board_rect := Rect2(origin, Vector2(side, side))
	var frame := board_rect.grow(cs * 0.27)

	# Luxury presentation: midnight enamel foundation, brushed-gold trim,
	# a second champagne bevel and a deep soft shadow.
	var shadow := UIKit.flat_style(_look.frame, int(cs * 0.42), _look.frame_edge, maxf(1.0, cs * 0.065), int(cs * 0.17))
	shadow.shadow_color = Color(0.0, 0.0, 0.0, 0.62)
	shadow.shadow_size = maxi(5, int(cs * 0.3))
	shadow.shadow_offset = Vector2(0.0, cs * 0.2)
	_canvas.draw_style_box(shadow, frame)
	var gold_rim := UIKit.flat_style(_look.rim, int(cs * 0.32), _look.rim_light, maxf(1.0, cs * 0.05), int(cs * 0.1))
	_canvas.draw_style_box(gold_rim, frame.grow(-cs * 0.045))
	var dark_bevel := UIKit.flat_style(_look.bevel, int(cs * 0.23), _look.bevel_edge, maxf(1.0, cs * 0.025), int(cs * 0.055))
	_canvas.draw_style_box(dark_bevel, board_rect.grow(-cs * 0.025))
	var inner := board_rect.grow(-cs * 0.11)
	_canvas.draw_rect(inner, _look.floor)

	for seat in BoardLayout.SEAT_COUNT:
		_draw_base(seat, cs)
	_draw_track(cs)
	_draw_home_columns(cs)
	_draw_centre(cs)

	# Fine metallic pinstripes and restrained glass reflections.
	_canvas.draw_rect(board_rect.grow(-cs * 0.075), _look.line, false, maxf(1.0, cs * 0.018), true)
	_canvas.draw_line(origin + Vector2(cs * 0.35, cs * 0.16), origin + Vector2(side * 0.58, cs * 0.16), Color(1, 1, 1, 0.32), maxf(1.0, cs * 0.025), true)
	_canvas.draw_line(origin + Vector2(cs * 0.16, cs * 0.35), origin + Vector2(cs * 0.16, side * 0.58), Color(1, 1, 1, 0.2), maxf(1.0, cs * 0.02), true)
	# Small gold corner studs give the frame a crafted, premium finish.
	for p in [origin + Vector2(cs * 0.16, cs * 0.16), origin + Vector2(side - cs * 0.16, cs * 0.16), origin + Vector2(cs * 0.16, side - cs * 0.16), origin + Vector2(side - cs * 0.16, side - cs * 0.16)]:
		_canvas.draw_circle(p, cs * 0.055, _look.rim_light)
		_canvas.draw_circle(p, cs * 0.027, _look.stud)


func _draw_luxury_cell(rect: Rect2, fill: Color, cs: float, radius_scale: float = 0.07) -> void:
	# Deep lower edge, satin enamel face and a fine warm-metal outline.
	var lower := rect.grow(-cs * 0.018)
	lower.position += Vector2(0.0, cs * 0.035)
	_canvas.draw_rect(lower, Color(0.015, 0.025, 0.05, 0.25))
	var tile := UIKit.flat_style(fill, maxi(2, int(cs * radius_scale)), _look.tile_edge, maxf(1.0, cs * 0.018), 0)
	_canvas.draw_style_box(tile, rect.grow(-cs * 0.035))
	_canvas.draw_line(rect.position + Vector2(cs * 0.13, cs * 0.1), rect.position + Vector2(rect.size.x - cs * 0.13, cs * 0.1), Color(1.0, 0.96, 0.84, 0.46), maxf(1.0, cs * 0.022), true)
	_canvas.draw_line(rect.position + Vector2(cs * 0.12, rect.size.y - cs * 0.1), rect.position + Vector2(rect.size.x - cs * 0.12, rect.size.y - cs * 0.1), Color(0.02, 0.035, 0.07, 0.24), maxf(1.0, cs * 0.02), true)


func _draw_base(seat: int, cs: float) -> void:
	var base := BoardLayout.base_rect(seat)
	var rect := grid_rect_to_local(Rect2(Vector2(base.position), Vector2(base.size)))
	var color := _seat_color(seat)
	var dark := color.darkened(0.34)
	# Saturated jewel-tone enamel with a gold keyline.
	var base_style := UIKit.flat_style(dark, int(cs * 0.22), _look.trim, maxf(1.0, cs * 0.035), int(cs * 0.045))
	_canvas.draw_style_box(base_style, rect.grow(-cs * 0.025))
	var inset := rect.grow(-cs * 0.62)
	var well := UIKit.flat_style(_look.well, int(cs * 0.18), _look.well_edge, maxf(1.0, cs * 0.035), 0)
	_canvas.draw_style_box(well, inset)
	# Inner dark-gold groove separates the home area from the track.
	_canvas.draw_rect(inset.grow(-cs * 0.09), _look.well_line, false, maxf(1.0, cs * 0.018), true)
	# The theme's ornament in the middle, and between the pawns' places.
	for spot in [Vector2.ZERO, Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]:
		BoardTheme.draw_ornament(_canvas, _look, inset.get_center() + spot * inset.size.x * 0.36, cs * (0.42 if spot == Vector2.ZERO else 0.27))
	for point in BoardLayout.base_slot_points(seat):
		var centre := grid_to_local(point)
		_canvas.draw_circle(centre + Vector2(0, cs * 0.055), cs * 0.65, Color(0.015, 0.025, 0.05, 0.3))
		_canvas.draw_circle(centre, cs * 0.61, _look.slot)
		_canvas.draw_arc(centre, cs * 0.61, PI, TAU, 40, _look.slot_light, maxf(1.5, cs * 0.06), true)
		_canvas.draw_arc(centre, cs * 0.61, 0.0, PI, 40, _look.slot_shade, maxf(1.5, cs * 0.05), true)
		_canvas.draw_circle(centre, cs * 0.48, Color(0.08, 0.1, 0.14, 0.055))


func _draw_track(cs: float) -> void:
	var track := BoardLayout.track_cells()
	for i in track.size():
		var cell: Vector2i = track[i]
		var rect := cell_rect(cell)
		var owner_seat := BoardLayout.seat_of_start_index(i)
		var fill: Color = _look.tile
		if owner_seat >= 0:
			fill = _seat_color(owner_seat).lightened(0.25)
		_draw_luxury_cell(rect, fill, cs)
		if BoardLayout.is_safe_index(i):
			var star_color: Color = _look.star if owner_seat < 0 else Color("fff4d5")
			_draw_star(rect.get_center(), cs * 0.34, star_color)
	for seat in BoardLayout.SEAT_COUNT:
		var entry := BoardLayout.track_cell(BoardLayout.home_entry_index(seat))
		var first: Vector2i = BoardLayout.home_column_cells(seat)[0]
		var direction := cell_rect(first).get_center() - cell_rect(entry).get_center()
		_draw_arrow(cell_rect(entry).get_center(), direction, cs * 0.3, _seat_color(seat))


func _draw_home_columns(cs: float) -> void:
	for seat in BoardLayout.SEAT_COUNT:
		var color := _seat_color(seat).lightened(0.2)
		for cell in BoardLayout.home_column_cells(seat):
			_draw_luxury_cell(cell_rect(cell), color, cs, 0.09)


func _draw_centre(cs: float) -> void:
	var centre := grid_rect_to_local(Rect2(Vector2(BoardLayout.CENTRE_RECT.position), Vector2(BoardLayout.CENTRE_RECT.size)))
	var medallion := UIKit.flat_style(_look.middle, int(cs * 0.16), _look.middle_edge, maxf(1.0, cs * 0.045), int(cs * 0.025))
	_canvas.draw_style_box(medallion, centre.grow(-cs * 0.025))
	for seat in BoardLayout.SEAT_COUNT:
		var points := PackedVector2Array()
		for p in BoardLayout.centre_triangle(seat):
			points.append(grid_to_local(p))
		_canvas.draw_colored_polygon(points, _seat_color(seat).darkened(0.08))
		points.append(points[0])
		_canvas.draw_polyline(points, _look.middle_line, maxf(1.0, cs * 0.04), true)
	_canvas.draw_arc(centre.get_center(), cs * 0.82, 0.0, TAU, 48, _look.ring, maxf(1.0, cs * 0.035), true)
	_canvas.draw_circle(centre.get_center(), cs * 0.11, _look.knob)
	_canvas.draw_circle(centre.get_center(), cs * 0.055, _look.knob_light)


func _draw_star(centre: Vector2, outer_radius: float, color: Color) -> void:
	var points := PackedVector2Array()
	for i in 10:
		var r := outer_radius if i % 2 == 0 else outer_radius * 0.45
		var angle := -PI / 2.0 + i * PI / 5.0
		points.append(centre + Vector2(cos(angle), sin(angle)) * r)
	_canvas.draw_colored_polygon(points, color)


func _draw_arrow(centre: Vector2, direction: Vector2, length: float, color: Color) -> void:
	var d := direction.normalized()
	var n := Vector2(-d.y, d.x)
	var points := PackedVector2Array([centre + d * length, centre - d * length * 0.6 + n * length * 0.75, centre - d * length * 0.6 - n * length * 0.75])
	_canvas.draw_colored_polygon(points, color)
