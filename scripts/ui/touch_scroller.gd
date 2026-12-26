class_name TouchScroller
extends Node
## Phone-style scrolling for a screen's ScrollContainer: drag anywhere, including on
## buttons and cards, and the page follows the finger; let go and it glides to a stop.
##
## Godot's own touch scrolling only starts when the finger lands on empty space, so
## on a page full of buttons and cards it often did not move at all, and its glide
## runs at the physics rate (60 a second) rather than with the screen. This follows
## the finger every frame and glides every frame. A drag that starts on a button
## cancels that button, so scrolling never presses anything; a tap still presses it.

## How far the finger must move (in screen units) before it is a scroll, not a tap.
const DRAG_THRESHOLD := 14.0
## How quickly a glide slows down (higher stops sooner).
const FRICTION := 2.6
## A glide below this speed (screen units a second) stops.
const MIN_SPEED := 18.0
## Fastest glide, so a flick never throws the page off wildly.
const MAX_SPEED := 9000.0
## Where the synthetic pointer goes to take a press away from a button.
const AWAY := Vector2(-100000, -100000)

enum State { IDLE, PENDING, DRAGGING, GLIDING }

## Turns the phone-style scrolling on where there is no touch screen (tests).
var force_enabled := false

var _scroll: ScrollContainer
var _state := State.IDLE
var _press_pos := Vector2.ZERO
var _finger_y := 0.0
var _start_scroll := 0.0
var _position := 0.0
var _velocity := 0.0
## Recent finger positions: [time in seconds, y].
var _samples: Array = []
var _synthetic := false


func _init(scroll: ScrollContainer) -> void:
	_scroll = scroll
	name = "TouchScroller"


func _ready() -> void:
	set_process(false)
	if enabled():
		# Godot's own touch dragging is left to this node.
		_scroll.scroll_deadzone = 100000


func enabled() -> bool:
	return force_enabled or DisplayServer.is_touchscreen_available()


## True while the page is following a finger or gliding.
func is_moving() -> bool:
	return _state == State.DRAGGING or _state == State.GLIDING


func _input(event: InputEvent) -> void:
	if _synthetic or not enabled() or _scroll == null or not _scroll.is_visible_in_tree():
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_on_press(button.position)
		else:
			_on_release()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_on_motion(motion.position)
		return
	# The touch events behind the emulated mouse ones: keep them away from the page while dragging.
	if (event is InputEventScreenDrag or event is InputEventScreenTouch) and _state == State.DRAGGING:
		get_viewport().set_input_as_handled()


func _on_press(at: Vector2) -> void:
	var gliding := _state == State.GLIDING and absf(_velocity) > 120.0
	_state = State.IDLE
	_velocity = 0.0
	set_process(false)
	if not _scrollable() or not _in_page(at):
		return
	_state = State.PENDING
	_press_pos = at
	_finger_y = at.y
	_start_scroll = float(_scroll.get_v_scroll_bar().value)
	_position = _start_scroll
	_samples = [[_now(), at.y]]
	if gliding:
		# A tap on a gliding page only stops it, like on a phone's own lists.
		_cancel_press.call_deferred()
		_begin_drag()


func _on_motion(at: Vector2) -> void:
	if _state == State.PENDING:
		var moved := at - _press_pos
		if absf(moved.y) >= DRAG_THRESHOLD and absf(moved.y) > absf(moved.x):
			_begin_drag()
			_cancel_press()
			# Start from here, so the page does not jump by the threshold.
			_press_pos = at
			_start_scroll = _position
		else:
			return
	if _state != State.DRAGGING:
		return
	_finger_y = at.y
	_samples.append([_now(), at.y])
	while _samples.size() > 2 and _now() - float(_samples[0][0]) > 0.1:
		_samples.pop_front()
	get_viewport().set_input_as_handled()


func _on_release() -> void:
	if _state == State.DRAGGING:
		get_viewport().set_input_as_handled()
		_velocity = clampf(-_finger_speed(), -MAX_SPEED, MAX_SPEED)
		_state = State.GLIDING if absf(_velocity) > MIN_SPEED else State.IDLE
		set_process(_state == State.GLIDING)
	elif _state == State.PENDING:
		_state = State.IDLE


func _begin_drag() -> void:
	_state = State.DRAGGING
	set_process(true)


## Finger speed over the last tenth of a second, in screen units a second (down is positive).
func _finger_speed() -> float:
	if _samples.size() < 2:
		return 0.0
	var first: Array = _samples[0]
	var last: Array = _samples[_samples.size() - 1]
	# A finger that stopped before lifting does not throw the page.
	if _now() - float(last[0]) > 0.08:
		return 0.0
	var dt: float = float(last[0]) - float(first[0])
	if dt <= 0.0:
		return 0.0
	return (float(last[1]) - float(first[1])) / dt


func _process(delta: float) -> void:
	var bar := _scroll.get_v_scroll_bar()
	var top := 0.0
	var bottom := maxf(0.0, bar.max_value - bar.page)
	if _state == State.DRAGGING:
		_position = clampf(_start_scroll - (_finger_y - _press_pos.y), top, bottom)
		# Keep the drag anchored when it runs into an end of the page.
		if _position <= top or _position >= bottom:
			_start_scroll = _position
			_press_pos.y = _finger_y
	elif _state == State.GLIDING:
		_position += _velocity * delta
		_velocity *= exp(-FRICTION * delta)
		if _position <= top or _position >= bottom or absf(_velocity) < MIN_SPEED:
			_position = clampf(_position, top, bottom)
			_state = State.IDLE
			set_process(false)
	else:
		set_process(false)
		return
	bar.value = _position


## Takes the press away from whatever the finger landed on, so lifting the finger
## after a scroll does not press a button.
func _cancel_press() -> void:
	_synthetic = true
	var away := InputEventMouseMotion.new()
	away.position = AWAY
	away.global_position = AWAY
	away.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(away)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = AWAY
	release.global_position = AWAY
	get_viewport().push_input(release)
	_synthetic = false


func _scrollable() -> bool:
	var bar := _scroll.get_v_scroll_bar()
	return bar.max_value - bar.page > 1.0


## True when the point is on this page, and not in a popup above it or in a smaller
## scroll area inside it (a chat log scrolls on its own).
func _in_page(at: Vector2) -> bool:
	if not _scroll.get_global_rect().has_point(at):
		return false
	var hit := _control_at(get_viewport(), at)
	if hit == null:
		return false
	var node: Node = hit
	while node != null:
		if node == _scroll:
			return true
		if node is ScrollContainer or node is Slider:
			return false
		node = node.get_parent()
	return false


## The control a press at `at` lands on: the last drawn visible control there that takes the mouse.
static func _control_at(node: Node, at: Vector2) -> Control:
	for i in range(node.get_child_count() - 1, -1, -1):
		var child := node.get_child(i)
		if child is CanvasItem and not (child as CanvasItem).visible:
			continue
		if child is Window or child is SubViewport:
			continue
		var found := _control_at(child, at)
		if found != null:
			return found
		var control := child as Control
		if control != null and control.mouse_filter != Control.MOUSE_FILTER_IGNORE and control.get_global_rect().has_point(at):
			return control
	return null


func _now() -> float:
	return Time.get_ticks_usec() / 1000000.0
