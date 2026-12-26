class_name AmbientLayer
extends Control
## Slow, soft movement behind every screen: a few coloured lights drift and some
## specks of light twinkle and float upwards. It redraws about 30 times a second
## with only a handful of shapes. With light effects it is drawn once and stays still.

const LIGHTS := [
	# colour, strength, size (share of screen width), path speed, path phase
	[Color("6d5cff"), 0.30, 1.10, 0.050, 0.0],
	[Color("2f7fe0"), 0.22, 0.90, 0.037, 2.1],
	[Color("ff6fb1"), 0.12, 0.75, 0.043, 4.2],
	[Color("ffb547"), 0.10, 0.80, 0.031, 1.0],
]
const SPECKS := 16

var _textures: Array[Texture2D] = []
var _specks: Array = []
var _time := 0.0
var _since_draw := 0.0
var _animated := true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_animated = Fx.full() and Fx.can_draw()
	for light in LIGHTS:
		_textures.append(BaseScreen._glow_texture(light[0], light[1]))
	for i in SPECKS:
		_specks.append({"x": randf(), "y": randf(), "speed": randf_range(0.006, 0.02), "phase": randf() * TAU, "size": randf_range(1.2, 2.6)})
	# Start somewhere along the paths, so screens do not all look the same.
	_time = randf() * 100.0
	set_process(_animated)


func _process(delta: float) -> void:
	_time += delta
	_since_draw += delta
	if _since_draw < 0.033:
		return
	_since_draw = 0.0
	for speck in _specks:
		speck.y -= speck.speed * 0.033
		if speck.y < -0.02:
			speck.y = 1.02
			speck.x = randf()
	queue_redraw()


func _draw() -> void:
	var s := size
	if s.x < 1.0 or s.y < 1.0:
		return
	for i in LIGHTS.size():
		var light: Array = LIGHTS[i]
		var d: float = maxf(s.x, 480.0) * float(light[2])
		var t: float = _time * float(light[3]) * TAU + float(light[4])
		# Each light wanders on its own slow loop over the screen.
		var centre := Vector2(s.x * (0.5 + 0.42 * sin(t)), s.y * (0.45 + 0.4 * sin(t * 0.7 + 1.3)))
		draw_texture_rect(_textures[i], Rect2(centre - Vector2(d, d) * 0.5, Vector2(d, d)), false)
	for speck in _specks:
		var glow := 0.5 + 0.5 * sin(_time * 1.6 + float(speck.phase))
		var at := Vector2(float(speck.x) * s.x, float(speck.y) * s.y)
		var r: float = speck.size
		draw_circle(at, r * 2.6, Color(1, 1, 1, 0.03 * glow))
		draw_circle(at, r, Color(1, 0.97, 0.88, 0.10 + 0.28 * glow))
