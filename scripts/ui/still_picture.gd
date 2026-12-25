class_name StillPicture
extends Control
## Shows a drawing that rarely changes without redrawing it every frame.
##
## A detailed drawing (the board, the background dots) is made of hundreds of small
## shapes, and the phone would send every one of them to the screen again each frame.
## This draws them once into a texture and then shows only that. Until the texture is
## ready, or where there is no screen, the shapes are drawn directly, so nothing flickers.

## Draws the picture on the canvas item it is given, in this control's coordinates.
var paint: Callable
## Room around the control for parts drawn outside it (frame, shadow), in pixels.
var margin := 0.0

var _viewport: SubViewport
var _canvas: Control
var _ready_to_show := false
## Counts requests, so an outdated texture is never shown.
var _turn := 0
var _scale := 1.0
var _plain: CanvasItemMaterial


func _init(p_paint: Callable) -> void:
	paint = p_paint
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Colours in a see-through texture are already multiplied by their alpha.
	_plain = CanvasItemMaterial.new()
	_plain.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA


func _ready() -> void:
	resized.connect(refresh)
	get_viewport().size_changed.connect(refresh)
	refresh()


func _notification(what: int) -> void:
	# Some phones drop textures while the app is in the background.
	if what == NOTIFICATION_APPLICATION_RESUMED and is_inside_tree():
		refresh()


## True once the texture is shown instead of the shapes.
func is_still() -> bool:
	return _ready_to_show


## The drawing changed: draw it again.
func refresh() -> void:
	_turn += 1
	_ready_to_show = false
	material = null
	queue_redraw()
	if not is_inside_tree() or size.x < 1.0 or size.y < 1.0 or DisplayServer.get_name() == "headless":
		return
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
		_canvas = Control.new()
		_canvas.draw.connect(func() -> void: paint.call(_canvas))
		_viewport.add_child(_canvas)
		add_child(_viewport)
	# As many pixels as the picture covers on the real screen, so it stays sharp.
	_scale = maxf(get_viewport().get_final_transform().get_scale().x, 0.1)
	_viewport.size = Vector2i(((size + Vector2.ONE * margin * 2.0) * _scale).ceil())
	_canvas.scale = Vector2.ONE * _scale
	_canvas.position = Vector2.ONE * margin * _scale
	_canvas.size = size
	_canvas.queue_redraw()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if turn != _turn or not is_inside_tree():
		return
	_ready_to_show = true
	material = _plain
	queue_redraw()


func _draw() -> void:
	if _ready_to_show:
		draw_texture_rect(_viewport.get_texture(), Rect2(Vector2.ONE * -margin, Vector2(_viewport.size) / _scale), false)
	else:
		paint.call(self)
