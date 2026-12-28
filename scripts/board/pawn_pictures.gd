class_name PawnPictures
extends Node
## One picture of a standing pawn for every colour on the board.
##
## A pawn is made of about sixty small shapes, and up to 24 pawns stand on a board. The
## phone would send all of those shapes to the screen every frame. This draws each colour
## once into a shared texture; pawns that stand still show that (see PawnToken). Until the
## texture is ready, or where there is no screen, pawns draw their shapes as before.

## The room for one pawn around the point between its feet, in units of its radius.
const ROOM := Rect2(-1.3, -2.7, 2.6, 3.0)
const DETAIL := 2.0

## Called when pawns should draw themselves again: the texture is ready, or outdated.
var changed: Callable
var _viewport: SubViewport
## seat -> column in the texture
var _columns: Dictionary = {}
var _looks: Dictionary = {}
var _radius := 0.0
var _cell := Vector2.ZERO
var _ready_to_show := false
## Counts requests, so an outdated texture is never shown.
var _turn := 0


func _ready() -> void:
	get_viewport().size_changed.connect(_again)


func _notification(what: int) -> void:
	# Some phones drop textures while the app is in the background.
	if what == NOTIFICATION_APPLICATION_RESUMED and is_inside_tree():
		_again()


## Can a pawn of this seat and look be shown from the texture?
func has(seat: int, look: String) -> bool:
	return _ready_to_show and _columns.has(seat) and str(_looks[seat]) == look


func texture() -> Texture2D:
	return _viewport.get_texture()


## The part of the texture with this seat's pawn.
func region(seat: int) -> Rect2:
	return Rect2(Vector2(_cell.x * int(_columns[seat]), 0.0), _cell)


## Draws the pictures: seat -> look, for pawns with this radius.
func refresh(looks: Dictionary, radius: float) -> void:
	_turn += 1
	_looks = looks.duplicate()
	var was_shown := _ready_to_show
	_ready_to_show = false
	if was_shown:
		_tell()
	if not is_inside_tree() or looks.is_empty() or radius <= 1.0 or DisplayServer.get_name() == "headless":
		return
	_radius = radius
	var turn := _turn
	# Layouts settle over a few frames; wait instead of making a texture for each.
	for i in 3:
		await get_tree().process_frame
		if turn != _turn or not is_inside_tree():
			return
	if _viewport == null:
		_viewport = SubViewport.new()
		_viewport.transparent_bg = true
		_viewport.disable_3d = true
		_viewport.gui_disable_input = true
		add_child(_viewport)
	for old in _viewport.get_children():
		old.queue_free()
	# More pixels than a pawn covers on the real screen, so faces stay sharp wherever
	# it stands between two pixels.
	var pixels := radius * DETAIL * maxf(get_viewport().get_final_transform().get_scale().x, 0.1)
	_cell = (ROOM.size * pixels).ceil()
	_viewport.size = Vector2i(int(_cell.x) * _looks.size(), int(_cell.y))
	_columns.clear()
	for seat in _looks:
		var model := PawnToken.new()
		model.seat = int(seat)
		model.look = str(_looks[seat])
		model.radius = radius
		model.model = true
		model.scale = _cell / (ROOM.size * radius)
		model.position = Vector2(_cell.x * _columns.size(), 0.0) - ROOM.position * radius * model.scale
		_columns[seat] = _columns.size()
		_viewport.add_child(model)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if turn != _turn or not is_inside_tree():
		return
	_ready_to_show = true
	_tell()


func _again() -> void:
	if _radius > 0.0:
		refresh(_looks, _radius)


func _tell() -> void:
	if changed.is_valid():
		changed.call()
