class_name DiceHalo
extends Control
## A soft gold glow and a slowly turning dashed ring behind the dice while it is
## waiting to be tapped. Neutral gold, so it never shows whose turn it is by colour.

var active := false:
	set(value):
		if active == value:
			return
		active = value
		_target = 1.0 if value else 0.0
		set_process(true)

var _glow: Texture2D
var _amount := 0.0
var _target := 0.0
var _turn := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	show_behind_parent = false
	_glow = BaseScreen._glow_texture(Palette.GOLD_TOP, 0.55)
	set_process(false)


func _process(delta: float) -> void:
	_amount = move_toward(_amount, _target, delta * 4.0)
	if Fx.full():
		_turn += delta * 1.1
	if _amount <= 0.0 and _target <= 0.0:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	if _amount <= 0.0:
		return
	var centre := size * 0.5
	var r := minf(size.x, size.y) * 0.5
	var pulse := 0.85 + 0.15 * sin(_turn * 3.2)
	var glow := r * 2.6 * pulse
	draw_texture_rect(_glow, Rect2(centre - Vector2(glow, glow) * 0.5, Vector2(glow, glow)), false, Color(1, 1, 1, _amount))
	# Eight short arcs around the dice, turning slowly.
	var ring_r := r * 0.98
	for i in 8:
		var a := _turn + TAU * i / 8.0
		draw_arc(centre, ring_r, a, a + TAU / 16.0, 6, Color(Palette.GOLD_TOP, 0.75 * _amount), maxf(2.0, r * 0.06), true)
