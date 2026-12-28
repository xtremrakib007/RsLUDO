class_name Fx
extends RefCounted
## Small, cheap visual effects that make the game feel alive: sparks, rings,
## confetti, a shine that sweeps across buttons, twinkles and light rays, plus a
## few motion helpers (pop in, count up, shake).
##
## Every effect is drawn with a handful of shapes and frees itself when done, so
## low-end phones stay smooth. "Light effects" (Settings) or a slow phone keeps
## the motion but drops the extra particles and the always-moving decorations.

const SETTINGS_PATH := "user://effects.cfg"
## Seat colours and gold, for confetti and sparks.
const PARTY_COLORS := [Color("e8413c"), Color("2fb457"), Color("f6c026"), Color("2f7fe0"), Color("ffe387"), Color("ffffff")]

static var _full: int = -1


## True when the full set of effects is on. Defaults to full on computers and to
## light on phones; the player can change it in Settings.
static func full() -> bool:
	if _full == -1:
		var config := ConfigFile.new()
		if config.load(SETTINGS_PATH) == OK and config.has_section_key("effects", "full"):
			_full = 1 if bool(config.get_value("effects", "full")) else 0
		else:
			_full = 0 if default_is_light() else 1
	return _full == 1


## Phones and tablets (the app, or the web game in a phone browser) start on
## light effects, so play is smooth on every phone. Computers start on full effects.
static func default_is_light() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


static func set_full(on: bool) -> void:
	_full = 1 if on else 0
	var config := ConfigFile.new()
	config.load(SETTINGS_PATH)
	config.set_value("effects", "full", on)
	config.save(SETTINGS_PATH)


## Forgets the cached setting (tests).
static func reset_cache() -> void:
	_full = -1


## True when there is a real screen to draw on (not the headless test runner).
static func can_draw() -> bool:
	return DisplayServer.get_name() != "headless"


# --- One-shot effects -------------------------------------------------------

## A burst of sparks flying out from `at` (in `parent`'s coordinates).
static func burst(parent: Node, at: Vector2, color: Color, count: int = 14, reach: float = 80.0, stars: bool = false) -> Node2D:
	if parent == null or not can_draw():
		return null
	var b := Burst.new()
	b.position = at
	b.setup(color, count if full() else maxi(4, int(count / 3.0)), reach, stars)
	parent.add_child(b)
	return b


## An expanding ring at `at`, like a shock wave or a soft landing puff.
static func ring(parent: Node, at: Vector2, color: Color, radius: float = 60.0, time: float = 0.45, width: float = 6.0) -> Node2D:
	if parent == null or not can_draw():
		return null
	var r := Ring.new()
	r.position = at
	r.color = color
	r.max_radius = radius
	r.life = time
	r.width = width
	parent.add_child(r)
	return r


## Confetti falling over the whole of `parent` for `seconds`.
static func confetti(parent: Control, seconds: float = 3.0, count: int = 70) -> Control:
	if parent == null or not can_draw():
		return null
	var c := Confetti.new()
	c.duration = seconds
	c.target_count = count if full() else maxi(16, int(count / 3.0))
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(c)
	return c


## Rockets that climb and burst over the whole of `parent`, with their sounds.
static func fireworks(parent: Control, shells: int = 10) -> Fireworks:
	if parent == null or not can_draw():
		return null
	var f := Fireworks.new()
	f.shells = shells if full() else maxi(4, int(shells * 0.7))
	f.sparks = 60 if full() else 39
	f.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(f)
	return f


# --- Decorations ------------------------------------------------------------

## A band of light that sweeps across `control` now and then. Inside a button it
## follows the button's rounded corners.
static func add_shine(control: Control, radius: float = 24.0, period: float = 4.0, strength: float = 0.32) -> Control:
	if control == null or not full() or not can_draw():
		return null
	var s := Shine.new()
	s.radius = radius
	s.period = period
	s.strength = strength
	s.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	control.add_child(s)
	return s


## Little stars that twinkle over `control`.
static func add_sparkles(control: Control, count: int = 10, color: Color = Color(1.0, 0.95, 0.75)) -> Control:
	if control == null or not can_draw():
		return null
	var s := Sparkles.new()
	s.count = count if full() else maxi(3, int(count / 3.0))
	s.color = color
	s.animated = full()
	s.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	control.add_child(s)
	return s


## Slowly turning rays of light, centred on `control`.
static func rays(color: Color = Color(1.0, 0.86, 0.45, 0.16), count: int = 12) -> Rays:
	var r := Rays.new()
	r.color = color
	r.count = count
	r.animated = full()
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


# --- Motion helpers -----------------------------------------------------------

## Fades and grows controls in one after another. Works for children of containers
## (it changes only scale and transparency, which containers leave alone).
static func enter(controls: Array, start_delay: float = 0.0, step: float = 0.045, from_scale: float = 0.94) -> void:
	var delay := start_delay
	for item in controls:
		var c := item as Control
		if c == null or not c.visible:
			continue
		pop_in(c, delay, from_scale)
		delay += step


## One control fades and grows in after `delay`.
static func pop_in(c: Control, delay: float = 0.0, from_scale: float = 0.9, time: float = 0.32) -> void:
	if not c.is_inside_tree():
		return
	c.modulate.a = 0.0
	c.pivot_offset = c.size * 0.5
	c.scale = Vector2(from_scale, from_scale)
	var tween := c.create_tween().set_parallel()
	tween.tween_property(c, "modulate:a", 1.0, time * 0.8).set_delay(delay)
	tween.tween_property(c, "scale", Vector2.ONE, time).set_delay(delay).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	# Containers may resize the control while it grows; keep it growing from its centre.
	tween.tween_callback(func() -> void: c.pivot_offset = c.size * 0.5).set_delay(delay)


## A quick bounce bigger and back.
static func pop(c: CanvasItem, amount: float = 1.15, time: float = 0.22) -> void:
	if c == null or not c.is_inside_tree():
		return
	if c is Control:
		(c as Control).pivot_offset = (c as Control).size * 0.5
	var tween := c.create_tween()
	tween.tween_property(c, "scale", Vector2(amount, amount), time * 0.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(c, "scale", Vector2.ONE, time * 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Counts a label up from `from` to `to`, using `pattern` (such as "+%d coins").
static func count_up(label: Label, from: int, to: int, time: float = 0.8, pattern: String = "%d", delay: float = 0.0) -> void:
	if label == null:
		return
	label.text = pattern % to
	if not label.is_inside_tree() or from == to:
		return
	label.text = pattern % from
	var tween := label.create_tween()
	tween.tween_method(func(v: float) -> void: label.text = pattern % roundi(v), float(from), float(to), time).set_delay(delay).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)


## Shakes a node around its current position for a moment.
static func shake(node: CanvasItem, strength: float = 8.0, time: float = 0.3) -> void:
	if node == null or not node.is_inside_tree() or not full():
		return
	var base: Vector2 = node.get("position")
	var tween := node.create_tween()
	var steps := 6
	for i in steps:
		var fade := 1.0 - float(i) / steps
		var offset := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * strength * fade
		tween.tween_property(node, "position", base + offset, time / (steps + 1))
	tween.tween_property(node, "position", base, time / (steps + 1))


## A slow, endless breathing (grow and shrink) for a control.
static func breathe(c: Control, amount: float = 1.04, period: float = 2.4) -> Tween:
	if c == null or not c.is_inside_tree() or not full():
		return null
	c.pivot_offset = c.size * 0.5
	c.resized.connect(func() -> void: c.pivot_offset = c.size * 0.5)
	var tween := c.create_tween().set_loops()
	tween.tween_property(c, "scale", Vector2(amount, amount), period * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(c, "scale", Vector2.ONE, period * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return tween


## A gentle, endless sway (tilt left and right) for a control.
static func sway(c: Control, degrees: float = 3.0, period: float = 3.0) -> Tween:
	if c == null or not c.is_inside_tree() or not full():
		return null
	c.pivot_offset = c.size * 0.5
	c.resized.connect(func() -> void: c.pivot_offset = c.size * 0.5)
	var tween := c.create_tween().set_loops()
	tween.tween_property(c, "rotation", deg_to_rad(degrees), period * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(c, "rotation", deg_to_rad(-degrees), period * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return tween


## Points of a rounded rectangle, for clipping drawn light to a button's shape.
static func rounded_rect_points(rect: Rect2, radius: float, segments: int = 4) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var points := PackedVector2Array()
	var corners := [
		[rect.position + Vector2(rect.size.x - r, r), -PI * 0.5],
		[rect.position + rect.size - Vector2(r, r), 0.0],
		[rect.position + Vector2(r, rect.size.y - r), PI * 0.5],
		[rect.position + Vector2(r, r), PI],
	]
	for corner in corners:
		var centre: Vector2 = corner[0]
		var start: float = corner[1]
		for i in segments + 1:
			var a := start + PI * 0.5 * float(i) / segments
			points.append(centre + Vector2(cos(a), sin(a)) * r)
	return points


## Four-point star outline, for twinkles.
static func star_points(centre: Vector2, outer: float, inner: float, points: int = 4, turn: float = 0.0) -> PackedVector2Array:
	var result := PackedVector2Array()
	for i in points * 2:
		var a := turn - PI * 0.5 + PI * float(i) / points
		var rad := outer if i % 2 == 0 else inner
		result.append(centre + Vector2(cos(a), sin(a)) * rad)
	return result


# --- The effect nodes ---------------------------------------------------------

## Sparks flying out and falling, then fading.
class Burst extends Node2D:
	var _parts: Array = []
	var _time := 0.0
	var _life := 0.7
	var _stars := false

	func setup(color: Color, count: int, reach: float, stars: bool) -> void:
		_stars = stars
		_life = 0.55 + reach / 400.0
		z_index = 20
		for i in count:
			var angle := randf() * TAU
			var speed := reach * randf_range(1.4, 2.6)
			var c: Color = color.lerp(Color.WHITE, randf_range(0.0, 0.45)) if randf() < 0.75 else Color(Fx.PARTY_COLORS[randi() % Fx.PARTY_COLORS.size()])
			_parts.append({
				"v": Vector2(cos(angle), sin(angle)) * speed,
				"p": Vector2.ZERO,
				"size": randf_range(reach * 0.035, reach * 0.075) + 1.5,
				"color": c,
				"spin": randf() * TAU,
			})

	func _process(delta: float) -> void:
		_time += delta
		if _time >= _life:
			queue_free()
			return
		for part in _parts:
			part.v *= pow(0.12, delta)
			part.v.y += 260.0 * delta
			part.p += part.v * delta
			part.spin += delta * 6.0
		queue_redraw()

	func _draw() -> void:
		var fade := 1.0 - _time / _life
		for part in _parts:
			var c: Color = part.color
			c.a *= fade
			var s: float = part.size * (0.6 + 0.4 * fade)
			if _stars:
				draw_colored_polygon(Fx.star_points(part.p, s * 1.6, s * 0.5, 4, part.spin), c)
			else:
				draw_circle(part.p, s, c)


## A circle that grows and fades.
class Ring extends Node2D:
	var color := Color.WHITE
	var max_radius := 60.0
	var life := 0.45
	var width := 6.0
	var _time := 0.0

	func _ready() -> void:
		z_index = 19

	func _process(delta: float) -> void:
		_time += delta
		if _time >= life:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var t := _time / life
		var eased := 1.0 - pow(1.0 - t, 3.0)
		var c := color
		c.a *= 1.0 - t
		draw_arc(Vector2.ZERO, max_radius * (0.25 + 0.75 * eased), 0.0, TAU, 40, c, maxf(1.0, width * (1.0 - t * 0.7)), true)


## Paper pieces falling, tumbling and swaying.
class Confetti extends Control:
	var duration := 3.0
	var target_count := 70
	var _pieces: Array = []
	var _time := 0.0
	var _spawned := 0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		z_index = 30

	func _spawn() -> void:
		var w := maxf(size.x, 1.0)
		_pieces.append({
			"p": Vector2(randf() * w, -randf_range(10.0, 80.0)),
			"vy": randf_range(160.0, 300.0),
			"sway": randf_range(20.0, 60.0),
			"phase": randf() * TAU,
			"spin": randf() * TAU,
			"spin_v": randf_range(-6.0, 6.0),
			"size": Vector2(randf_range(8.0, 14.0), randf_range(5.0, 9.0)) * clampf(w / 720.0, 0.8, 1.6),
			"color": Fx.PARTY_COLORS[randi() % Fx.PARTY_COLORS.size()],
		})

	func _process(delta: float) -> void:
		_time += delta
		# Spread the pieces over the first part of the duration.
		var due := int(target_count * clampf(_time / maxf(0.1, duration * 0.6), 0.0, 1.0))
		while _spawned < due:
			_spawn()
			_spawned += 1
		var alive: Array = []
		for piece in _pieces:
			piece.p.y += piece.vy * delta
			piece.phase += delta * 3.0
			piece.spin += piece.spin_v * delta
			if piece.p.y < size.y + 30.0:
				alive.append(piece)
		_pieces = alive
		if _spawned >= target_count and _pieces.is_empty():
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		for piece in _pieces:
			var pos: Vector2 = piece.p + Vector2(sin(piece.phase) * piece.sway, 0.0)
			# Flipping paper: the width shrinks and grows as it turns.
			var s: Vector2 = piece.size
			s.x *= absf(cos(piece.spin))
			draw_set_transform(pos, piece.spin * 0.5, Vector2.ONE)
			draw_rect(Rect2(-s * 0.5, s), piece.color)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Fireworks: each rocket climbs with a trail, then bursts into sparks that fall and fade.
class Fireworks extends Control:
	const CLIMB := 0.75
	const GLOW := 1.5
	var shells := 10
	var sparks := 54
	## Rockets in the air: {from, to, time, color, second, burst, parts, big}
	var _rockets: Array = []
	var _sent := 0
	var _until_next := 0.15

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		z_index = 29

	func _process(delta: float) -> void:
		_until_next -= delta
		if _sent < shells and _until_next <= 0.0:
			_send()
		for rocket in _rockets:
			rocket.time += delta
			if not rocket.burst and rocket.time >= CLIMB:
				_burst(rocket)
			elif rocket.burst:
				for part in rocket.parts:
					part.v *= pow(0.16, delta)
					part.v.y += rocket.reach * 0.55 * delta
					part.p += part.v * delta
		_rockets = _rockets.filter(func(rocket: Dictionary) -> bool: return rocket.time < CLIMB + GLOW)
		if _sent >= shells and _rockets.is_empty():
			queue_free()
			return
		queue_redraw()

	func _send() -> void:
		# From side to side, so that neighbours do not cover each other.
		var side := 0.27 if _sent % 2 == 0 else 0.73
		var top := Vector2(size.x * (side + randf_range(-0.17, 0.17)), size.y * randf_range(0.10, 0.42))
		var color: Color = Fx.PARTY_COLORS[(_sent * 2 + randi() % 2) % Fx.PARTY_COLORS.size()]
		_rockets.append({
			"from": Vector2(lerpf(top.x, size.x * 0.5, 0.35), size.y + 10.0), "to": top, "time": 0.0,
			"color": color.lightened(0.15), "second": Color(Fx.PARTY_COLORS[randi() % Fx.PARTY_COLORS.size()]).lightened(0.3),
			"burst": false, "parts": [], "reach": minf(size.x, size.y) * randf_range(0.30, 0.46),
		})
		_sent += 1
		# The last few go up together.
		_until_next = 0.22 if shells - _sent < 3 else randf_range(0.42, 0.62)
		AudioManager.play_firework_launch()

	func _burst(rocket: Dictionary) -> void:
		rocket.burst = true
		for i in sparks:
			# An outer ball in one colour with a smaller one inside in another.
			var inner := i % 3 == 0
			var angle := TAU * i / float(sparks) + randf_range(-0.05, 0.05)
			var speed: float = rocket.reach * (randf_range(0.75, 1.0) if inner else randf_range(1.6, 1.95))
			rocket.parts.append({"p": Vector2.ZERO, "v": Vector2.from_angle(angle) * speed, "inner": inner})
		AudioManager.play_firework_boom()

	func _draw() -> void:
		var thick := clampf(minf(size.x, size.y) / 200.0, 2.0, 6.0)
		for rocket in _rockets:
			if not rocket.burst:
				var u: float = rocket.time / CLIMB
				var climbed := 1.0 - (1.0 - u) * (1.0 - u)
				var tail := maxf(0.0, climbed - 0.13)
				var head: Vector2 = rocket.from.lerp(rocket.to, climbed)
				draw_line(rocket.from.lerp(rocket.to, tail), head, Color(1.0, 0.8, 0.4, 0.45), thick, true)
				draw_circle(head, thick * 1.1, Color("fff3c4"))
				continue
			var t: float = (rocket.time - CLIMB) / GLOW
			if t < 0.2:
				# The flash: soft at the edge, bright in the middle.
				for ring in 14:
					draw_circle(rocket.to, rocket.reach * (0.6 - 0.042 * ring), Color(Color(rocket.color).lerp(Color.WHITE, ring / 14.0), 0.06 * (1.0 - t / 0.2)))
			var fade := 1.0 - t * t
			for part in rocket.parts:
				var at: Vector2 = rocket.to + part.p
				var c := Color(rocket.second if part.inner else rocket.color, fade)
				var trail: Vector2 = part.v * 0.07 + (part.p as Vector2).normalized() * rocket.reach * 0.10 * fade
				draw_line(at - trail, at, Color(c, fade * 0.55), thick * 1.2, true)
				draw_circle(at, thick * (1.7 - 0.7 * t), c)
				draw_circle(at, thick * 0.7, Color(1.0, 1.0, 1.0, fade * 0.8))


## A slanted band of light that sweeps across now and then.
class Shine extends Control:
	var radius := 24.0
	var period := 4.0
	var strength := 0.32
	var _t := -1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_process(false)
		_wait_for_next(randf_range(0.6, period))

	func _wait_for_next(seconds: float) -> void:
		var tween := create_tween()
		tween.tween_interval(seconds)
		tween.tween_callback(func() -> void:
			_t = 0.0
			set_process(true))

	func _process(delta: float) -> void:
		_t += delta / 0.75
		if _t >= 1.0:
			_t = -1.0
			set_process(false)
			queue_redraw()
			_wait_for_next(period + randf_range(-0.6, 0.6))
			return
		queue_redraw()

	func _draw() -> void:
		if _t < 0.0 or size.x < 4.0 or size.y < 4.0:
			return
		var band := size.y * 0.55
		var slant := size.y * 0.6
		var x := lerpf(-band - slant, size.x + band, _t)
		var shape := PackedVector2Array([
			Vector2(x + slant, 0), Vector2(x + slant + band, 0),
			Vector2(x + band, size.y), Vector2(x, size.y),
		])
		var outline := Fx.rounded_rect_points(Rect2(Vector2(2, 2), size - Vector2(4, 9)), radius)
		var alpha := strength * sin(_t * PI)
		for piece in Geometry2D.intersect_polygons(shape, outline):
			draw_colored_polygon(piece, Color(1, 1, 1, alpha))


## Small four-point stars that fade in and out at random spots.
class Sparkles extends Control:
	var count := 10
	var color := Color(1.0, 0.95, 0.75)
	var animated := true
	var _stars: Array = []
	var _time := 0.0
	var _since_draw := 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		for i in count:
			_stars.append({"p": Vector2(randf(), randf()), "phase": randf() * TAU, "speed": randf_range(1.2, 2.4), "size": randf_range(0.6, 1.0)})
		set_process(animated)

	func _process(delta: float) -> void:
		_time += delta
		_since_draw += delta
		# About 30 redraws a second is plenty for a twinkle.
		if _since_draw >= 0.033:
			_since_draw = 0.0
			queue_redraw()

	func _draw() -> void:
		var unit := clampf(minf(size.x, size.y) * 0.035, 4.0, 12.0)
		for star in _stars:
			var glow := 0.5 + 0.5 * sin(_time * star.speed + star.phase) if animated else 0.7
			if glow < 0.05:
				continue
			var r: float = unit * star.size * (0.6 + 0.4 * glow)
			var at: Vector2 = star.p * size
			var c := color
			c.a = glow * 0.9
			draw_circle(at, r * 1.2, Color(c, c.a * 0.18))
			draw_colored_polygon(Fx.star_points(at, r, r * 0.28), c)
			# Each star slowly moves to a new spot after it fades out.
			if animated and glow < 0.08:
				star.p = Vector2(randf(), randf())


## Light rays around a centre, slowly turning.
class Rays extends Control:
	var color := Color(1.0, 0.86, 0.45, 0.16)
	var count := 12
	var animated := true
	## When above 0, the rays reach this share of the shorter side; otherwise past the corners.
	var reach_factor := 0.0
	var _turn := 0.0
	var _since_draw := 0.0

	func _ready() -> void:
		set_process(animated)

	func _process(delta: float) -> void:
		_turn += delta * 0.25
		_since_draw += delta
		if _since_draw >= 0.04:
			_since_draw = 0.0
			queue_redraw()

	func _draw() -> void:
		var centre := size * 0.5
		var reach := minf(size.x, size.y) * reach_factor if reach_factor > 0.0 else size.length() * 0.6
		var half := PI / count * 0.45
		for i in count:
			var a := _turn + TAU * float(i) / count
			var tri := PackedVector2Array([
				centre,
				centre + Vector2(cos(a - half), sin(a - half)) * reach,
				centre + Vector2(cos(a + half), sin(a + half)) * reach,
			])
			draw_polygon(tri, PackedColorArray([color, Color(color, 0.0), Color(color, 0.0)]))
		# A soft glow in the middle.
		for k in 4:
			draw_circle(centre, reach * (0.16 + k * 0.07), Color(color, color.a * 0.45))
