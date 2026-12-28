class_name SixBoardLayout
extends RefCounted
## Pure geometry of the six-armed board for five and six players. No drawing, no game state.
##
## Six arms, each 3 squares wide and 6 long, stand around a hexagon in the middle. Every
## arm has the same 13 track squares and 5 home squares as an arm of the four-armed board
## (see BoardLayout), so the walk is the same, only longer.
##
## Points are in squares, measured from the board's top-left corner, like BoardLayout's.
## Yards go clockwise: 0 = top left, 1 = top, 2 = top right, 3 = bottom right,
## 4 = bottom, 5 = bottom left. Seat 0's arm points left, as on the four-armed board.

const ARMS := BoardLayout.SIX_ARMS
const ARM_LENGTH := 6
## From the centre to the inner end of an arm (the middle hexagon has sides of 3).
const INNER := 2.5980762
## From the centre to the outer end of an arm.
const OUTER := INNER + ARM_LENGTH
## The board's six corners are rounded with this radius.
const CORNER_RADIUS := 3.5
## From the centre to the tip of a rounded corner.
const TIP := (OUTER - CORNER_RADIUS) / 0.8660254 + CORNER_RADIUS
const SIZE := Vector2(OUTER * 2.0, TIP * 2.0)
const CENTRE := SIZE * 0.5
## The round well where the pawns wait: how far from the centre, and how big.
const YARD_DISTANCE := 7.3
const YARD_RADIUS := 1.82
const SLOT_OFFSETS := [Vector2(-0.82, -0.82), Vector2(0.82, -0.82), Vector2(0.82, 0.82), Vector2(-0.82, 0.82)]
const FINISH_DISTANCE := 1.75


## Screen angle of the arm that seat's pawns start on and come home through.
static func arm_angle(seat: int) -> float:
	return PI + TAU * seat / ARMS


## Screen angle of the seat's yard: half an arm clockwise of its arm.
static func yard_angle(seat: int) -> float:
	return arm_angle(seat) + TAU / ARMS * 0.5


## Centre of an arm's square: `row` 0 (inner end) to 5, `side` -1, 0 or 1 (clockwise side).
static func arm_point(arm: int, row: int, side: int) -> Vector2:
	var out := Vector2.from_angle(arm_angle(arm))
	return CENTRE + out * (INNER + row + 0.5) + Vector2(-out.y, out.x) * side


## The arm a track square belongs to.
static func track_arm(index: int) -> int:
	var i := posmod(index, BoardLayout.track_length(ARMS))
	var seat := floori(float(i) / BoardLayout.SEGMENT_LENGTH)
	return seat if i % BoardLayout.SEGMENT_LENGTH < 5 else (seat + 1) % ARMS


static func track_point(index: int) -> Vector2:
	var step := posmod(index, BoardLayout.SEGMENT_LENGTH)
	var arm := track_arm(index)
	if step < 5:
		return arm_point(arm, 4 - step, 1)
	if step < 11:
		return arm_point(arm, step - 5, -1)
	return arm_point(arm, ARM_LENGTH - 1, step - 11)


static func home_column_point(seat: int, index: int) -> Vector2:
	return arm_point(seat, BoardLayout.HOME_COLUMN_LENGTH - 1 - index, 0)


static func finish_point(seat: int) -> Vector2:
	return CENTRE + Vector2.from_angle(arm_angle(seat)) * FINISH_DISTANCE


static func yard_centre(seat: int) -> Vector2:
	return CENTRE + Vector2.from_angle(yard_angle(seat)) * YARD_DISTANCE


static func progress_point(seat: int, progress: int) -> Vector2:
	var last := BoardLayout.last_track_progress(ARMS)
	if progress <= last:
		return track_point(BoardLayout.start_index(seat) + progress)
	if progress < BoardLayout.finish_progress(ARMS):
		return home_column_point(seat, progress - last - 1)
	return finish_point(seat)


## The seat's piece of the middle hexagon.
static func centre_triangle(seat: int) -> PackedVector2Array:
	var a := arm_angle(seat)
	return PackedVector2Array([CENTRE, CENTRE + Vector2.from_angle(a - PI / 6.0) * 3.0, CENTRE + Vector2.from_angle(a + PI / 6.0) * 3.0])


## The seat's yard: the corner of the board between its arm and the next one.
static func yard_shape(seat: int) -> PackedVector2Array:
	var points := PackedVector2Array([CENTRE + Vector2.from_angle(yard_angle(seat)) * 3.0])
	points.append(_arm_corner(seat, 1))
	points.append_array(_rounded_corner(seat, OUTER, CORNER_RADIUS))
	points.append(_arm_corner(seat + 1, -1))
	return points


## The outline of the board, `grow` squares outside it (inside when negative).
static func outline(grow: float = 0.0) -> PackedVector2Array:
	var points := PackedVector2Array()
	for seat in ARMS:
		points.append_array(_rounded_corner(seat, OUTER + grow, CORNER_RADIUS + grow))
	return points


## The outer corner of an arm on one side.
static func _arm_corner(arm: int, side: int) -> Vector2:
	var out := Vector2.from_angle(arm_angle(arm))
	return CENTRE + out * OUTER + Vector2(-out.y, out.x) * 1.5 * side


## The rounded board corner beside a seat's yard, clockwise.
static func _rounded_corner(seat: int, apothem: float, radius: float) -> PackedVector2Array:
	var angle := yard_angle(seat)
	var middle := CENTRE + Vector2.from_angle(angle) * (apothem - radius) / cos(PI / 6.0)
	var points := PackedVector2Array()
	for i in 13:
		points.append(middle + Vector2.from_angle(angle + lerpf(-PI / 6.0, PI / 6.0, i / 12.0)) * radius)
	return points
