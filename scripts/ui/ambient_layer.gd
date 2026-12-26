class_name AmbientLayer
extends Control
## Slow, soft movement behind menu screens: a few coloured lights drift and some
## specks of light twinkle and float upwards. Only used with full effects.
##
## The lights are big and soft, so they are drawn into a small picture (a quarter of
## the screen's pixels) about 12 times a second, and that one picture is stretched
## over the screen. The phone then fills the screen once for all the lights, instead
## of once per light every frame. The specks are tiny and drawn directly.

const LIGHTS := [
	# colour, strength, size (share of screen width), path speed, path phase
	[Color("6d5cff"), 0.30, 1.10, 0.050, 0.0],
	[Color("2f7fe0"), 0.22, 0.90, 0.037, 2.1],
	[Color("ff6fb1"), 0.12, 0.75, 0.043, 4.2],
	[Color("ffb547"), 0.10, 0.80, 0.031, 1.0],
]
const SPECKS := 12
## Share of the screen's pixels the lights are drawn at.
const LIGHT_RESOLUTION := 0.25
## Seconds between redraws of the lights, and of the specks.
const LIGHT_STEP := 0.083
const SPECK_STEP := 0.05

var _textures: Array[Texture2D] = []
var _specks: Array = []
var _time := 0.0
var _since_lights := 0.0
var _since_specks := 0.0
var _viewport: SubViewport
var _canvas: Control
var _lights: TextureRect
var _speck_layer: Control


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not Fx.can_draw():
		set_process(false)
		return
	for light in LIGHTS:
		_textures.append(BaseScreen._glow_texture(light[0], light[1]))
	for i in SPECKS:
		_specks.append({"x": randf(), "y": randf(), "speed": randf_range(0.006, 0.02), "phase": randf() * TAU, "size": randf_range(1.2, 2.6)})
	# Start somewhere along the paths, so screens do not all look the same.
	_time = randf() * 100.0
	_viewport = SubViewport.new()
	_viewport.transparent_bg = true
	_viewport.disable_3d = true
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_canvas = Control.new()
	_canvas.draw.connect(_draw_lights)
	_viewport.add_child(_canvas)
	add_child(_viewport)
	_lights = TextureRect.new()
	_lights.texture = _viewport.get_texture()
	_lights.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_lights.stretch_mode = TextureRect.STRETCH_SCALE
	_lights.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_lights.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lights.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Colours in a see-through texture are already multiplied by their alpha.
	var plain := CanvasItemMaterial.new()
	plain.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_lights.material = plain
	add_child(_lights)
	_speck_layer = Control.new()
	_speck_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_speck_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_speck_layer.draw.connect(_draw_specks)
	add_child(_speck_layer)
	resized.connect(_fit)
	_fit()


func _fit() -> void:
	if _viewport == null or size.x < 1.0 or size.y < 1.0:
		return
	var px := size * maxf(get_viewport().get_final_transform().get_scale().x, 0.1) * LIGHT_RESOLUTION
	_viewport.size = Vector2i(maxi(16, ceili(px.x)), maxi(16, ceili(px.y)))
	_canvas.size = Vector2(_viewport.size)
	_redraw_lights()


func _process(delta: float) -> void:
	_time += delta
	_since_lights += delta
	_since_specks += delta
	if _since_lights >= LIGHT_STEP:
		_since_lights = 0.0
		_redraw_lights()
	if _since_specks >= SPECK_STEP:
		for speck in _specks:
			speck.y -= speck.speed * _since_specks
			if speck.y < -0.02:
				speck.y = 1.02
				speck.x = randf()
		_since_specks = 0.0
		_speck_layer.queue_redraw()


func _redraw_lights() -> void:
	if _canvas == null:
		return
	_canvas.queue_redraw()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## The drifting lights, drawn into the small picture.
func _draw_lights() -> void:
	var s := _canvas.size
	for i in LIGHTS.size():
		var light: Array = LIGHTS[i]
		var d: float = maxf(s.x, 120.0) * float(light[2])
		var t: float = _time * float(light[3]) * TAU + float(light[4])
		# Each light wanders on its own slow loop over the screen.
		var centre := Vector2(s.x * (0.5 + 0.42 * sin(t)), s.y * (0.45 + 0.4 * sin(t * 0.7 + 1.3)))
		_canvas.draw_texture_rect(_textures[i], Rect2(centre - Vector2(d, d) * 0.5, Vector2(d, d)), false)


func _draw_specks() -> void:
	var s := _speck_layer.size
	for speck in _specks:
		var glow := 0.5 + 0.5 * sin(_time * 1.6 + float(speck.phase))
		var at := Vector2(float(speck.x) * s.x, float(speck.y) * s.y)
		_speck_layer.draw_circle(at, float(speck.size), Color(1, 0.97, 0.88, 0.10 + 0.28 * glow))
