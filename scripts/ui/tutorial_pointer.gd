class_name TutorialPointer
extends Control
## A bouncing gold arrow over the thing to tap, and a ring on the square a pawn goes to.
## Both follow functions, so they stay right when the screen changes size.

var _at: Callable
var _target: Callable
var _radius: Callable
var _time := 0.0


func _init() -> void:
	name = "Pointer"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clear()


func point_at(at: Callable, target: Callable = Callable(), radius: Callable = Callable()) -> void:
	_at = at
	_target = target
	_radius = radius
	visible = true
	set_process(true)


func clear() -> void:
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	if not _at.is_valid():
		return
	if _target.is_valid():
		var r := float(_radius.call())
		draw_arc(_target.call(), r * (1.0 + 0.12 * sin(_time * 5.0)), 0.0, TAU, 32, Color(0.1, 0.06, 0.0, 0.6), r * 0.34, true)
		draw_arc(_target.call(), r * (1.0 + 0.12 * sin(_time * 5.0)), 0.0, TAU, 32, Palette.GOLD_TOP, r * 0.2, true)
	var at: Vector2 = _at.call()
	var bounce := 6.0 + 9.0 * absf(sin(_time * 4.0))
	var turn := 0.0
	var tip := at - Vector2(0.0, bounce)
	if _target.is_valid():
		# The square is just above the pawn: the arrow comes from the left, not to cover it.
		var r := float(_radius.call())
		var way: Vector2 = _target.call() - at
		if absf(way.x) < r * 2.0 and way.y < r * 2.0 and way.y > -r * 7.0:
			turn = -PI / 2.0
			tip = at + Vector2(-r * 1.4 - bounce, r * 1.2)
	var shape := PackedVector2Array([Vector2(0, 0), Vector2(-26, -28), Vector2(-11, -28), Vector2(-11, -58), Vector2(11, -58), Vector2(11, -28), Vector2(26, -28)])
	for i in shape.size():
		shape[i] = tip + shape[i].rotated(turn)
	draw_colored_polygon(shape, Palette.GOLD_TOP)
	shape.append(shape[0])
	draw_polyline(shape, Color("5a3200"), 4.0, true)
