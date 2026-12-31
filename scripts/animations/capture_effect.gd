class_name CaptureEffect
extends Node2D
## One short visual effect drawn in code. `progress` runs 0 -> 1 (tweened by
## CaptureAnimator) and the animator frees it afterwards. Stylized action, no gore.

enum Kind { BEAM, SLASH, SPARKLES, BURST, CONFETTI, POOF, CHARGE, FLASH, SHOCKWAVE, DEBRIS, SPEEDLINES, DUST, BLOOD_SPLATTER, TRACER, MUZZLE_FLASH, SMOKE, CASING, GLINT, GUST, LEAVES, CANNON, ANVIL, LAUGH, STORM, LIGHTNING, ZAP, ENERGY_BEAM, TRAIL }

var kind: int = Kind.BURST
var from_point: Vector2 = Vector2.ZERO
var to_point: Vector2 = Vector2.ZERO
var color: Color = Color.WHITE
var size_px: float = 40.0
var text: String = ""
## Extra angle for slashes (radians).
var angle: float = 0.0
## Cannon only: 1 at the moment of the shot, the barrel kicks back as it falls to 0.
var recoil: float = 0.0:
	set(value):
		recoil = value
		queue_redraw()
## Cannon only: a lit fuse sparkles while this is above 0.
var fuse: float = 0.0:
	set(value):
		fuse = value
		queue_redraw()
## Cannon only: a little nervous wobble, radians.
var wobble: float = 0.0:
	set(value):
		wobble = value
		queue_redraw()
var progress: float = 0.0:
	set(value):
		progress = value
		queue_redraw()


static func create(p_kind: int, p_from: Vector2, p_to: Vector2, p_color: Color, p_size: float, p_text: String = "") -> CaptureEffect:
	var effect := CaptureEffect.new()
	effect.kind = p_kind
	effect.from_point = p_from
	effect.to_point = p_to
	effect.color = p_color
	effect.size_px = p_size
	effect.text = p_text
	effect.z_index = 20
	return effect


## Repeatable pseudo-random number in 0..1 for particle i.
static func _rand(i: int, salt: int) -> float:
	return fposmod(sin(float(i * 12.9898 + salt * 78.233)) * 43758.5453, 1.0)


func _fade(from_t: float) -> float:
	return 1.0 - clampf((progress - from_t) / (1.0 - from_t), 0.0, 1.0)


func _draw() -> void:
	match kind:
		Kind.BEAM:
			_draw_beam()
		Kind.SLASH:
			_draw_slash()
		Kind.SPARKLES:
			_draw_sparkles()
		Kind.BURST:
			_draw_burst()
		Kind.CONFETTI:
			_draw_confetti()
		Kind.POOF:
			_draw_poof()
		Kind.CHARGE:
			_draw_charge()
		Kind.FLASH:
			_draw_flash()
		Kind.SHOCKWAVE:
			_draw_shockwave()
		Kind.DEBRIS:
			_draw_debris()
		Kind.SPEEDLINES:
			_draw_speedlines()
		Kind.DUST:
			_draw_dust()
		Kind.BLOOD_SPLATTER:
			_draw_blood_splatter()
		Kind.TRACER:
			_draw_tracer()
		Kind.MUZZLE_FLASH:
			_draw_muzzle_flash()
		Kind.SMOKE:
			_draw_smoke()
		Kind.CASING:
			_draw_casing()
		Kind.GLINT:
			_draw_glint()
		Kind.GUST:
			_draw_gust()
		Kind.LEAVES:
			_draw_leaves()
		Kind.CANNON:
			_draw_cannon()
		Kind.ANVIL:
			_draw_anvil()
		Kind.LAUGH:
			_draw_laugh()
		Kind.STORM:
			_draw_storm()
		Kind.LIGHTNING:
			_draw_lightning()
		Kind.ZAP:
			_draw_zap()
		Kind.ENERGY_BEAM:
			_draw_energy_beam()
		Kind.TRAIL:
			_draw_trail()


## The sky darkens over the whole board (from_point to to_point) and clouds gather at the top.
func _draw_storm() -> void:
	var strength := clampf(progress * 6.0, 0.0, 1.0) * _fade(0.75)
	draw_rect(Rect2(from_point, to_point - from_point), Color(0.02, 0.03, 0.12, 0.5 * strength))
	var at := Vector2(angle, from_point.y)
	for i in 9:
		var p := at + Vector2((i - 4) * size_px * 0.42 + sin(progress * 5.0 + i) * size_px * 0.06, (i % 2) * size_px * 0.16)
		draw_circle(p, size_px * (0.36 + 0.1 * _rand(i, 40)), Color(0.2, 0.23, 0.36, 0.9 * strength))
	for i in 7:
		draw_circle(at + Vector2((i - 3) * size_px * 0.42, -size_px * 0.1), size_px * 0.26, Color(0.36, 0.41, 0.56, 0.8 * strength))


## A jagged bolt between two points. It takes a new shape a few times a second.
func _bolt(a: Vector2, b: Vector2, shape: int, sway: float, width: float, alpha: float) -> PackedVector2Array:
	var points := PackedVector2Array([a])
	var side := (b - a).orthogonal().normalized()
	var count := clampi(int(a.distance_to(b) / maxf(size_px * 0.28, 1.0)), 3, 14)
	for i in range(1, count):
		points.append(a.lerp(b, float(i) / count) + side * (_rand(i, shape) - 0.5) * sway)
	points.append(b)
	draw_polyline(points, Color(0.3, 0.6, 1.0, 0.35 * alpha), width * 4.0, true)
	draw_polyline(points, Color(0.55, 0.85, 1.0, 0.9 * alpha), width * 1.8, true)
	draw_polyline(points, Color(1, 1, 1, alpha), width * 0.8, true)
	return points


## Lightning striking from the sky, with side branches and a glow where it lands.
func _draw_lightning() -> void:
	var fade := _fade(0.6)
	var shape := 50 + int(progress * 5.0)
	var main := _bolt(from_point, to_point, shape, size_px * 0.7, size_px * 0.09, fade)
	for i in range(1, main.size() - 1, 2):
		var out := Vector2((1.0 if i % 4 == 1 else -1.0) * size_px * (0.4 + 0.4 * _rand(i, shape + 1)), size_px * 0.5)
		_bolt(main[i], main[i] + out, shape + i, size_px * 0.3, size_px * 0.04, fade * 0.8)
	draw_circle(to_point, size_px * 0.5, Color(0.5, 0.8, 1.0, 0.35 * fade))
	draw_circle(to_point, size_px * 0.2, Color(1, 1, 1, 0.9 * fade))


## Small bolts running out along the ground in every direction.
func _draw_zap() -> void:
	var fade := _fade(0.45)
	var shape := 80 + int(progress * 6.0)
	var reach := size_px * (0.5 + 1.3 * clampf(progress * 3.0, 0.0, 1.0))
	for i in 7:
		var a := i * TAU / 7.0 + _rand(i, 81) * 0.5
		var tip := to_point + Vector2(cos(a), sin(a) * 0.55) * reach * (0.7 + 0.5 * _rand(i, 82))
		_bolt(to_point, tip, shape + i * 3, size_px * 0.4, size_px * 0.05, fade)


## The armour's energy beam: a steady bright line with rings running along it.
func _draw_energy_beam() -> void:
	var tip := from_point.lerp(to_point, clampf(progress * 6.0, 0.0, 1.0))
	var fade := _fade(0.75)
	var width := size_px * 0.26 * (1.0 + 0.12 * sin(progress * 70.0)) * (0.4 + 0.6 * fade)
	draw_line(from_point, tip, Color(color, 0.22 * fade), width * 2.8, true)
	draw_line(from_point, tip, Color(color, 0.85 * fade), width * 1.3, true)
	draw_line(from_point, tip, Color(1, 1, 1, fade), width * 0.6, true)
	var across := (to_point - from_point).orthogonal().normalized() * width
	for i in 4:
		var p := from_point.lerp(tip, fposmod(progress * 4.0 + i * 0.25, 1.0))
		draw_line(p - across, p + across, Color(1, 1, 1, 0.7 * fade), maxf(1.0, width * 0.16), true)
	draw_circle(from_point, width * 1.1, Color(1, 1, 1, 0.9 * fade))
	draw_circle(tip, width * (1.5 + 0.3 * sin(progress * 90.0)), Color(color.lightened(0.5), 0.8 * fade))


## The streak left behind by something very fast.
func _draw_trail() -> void:
	var fade := 1.0 - progress
	var side := (to_point - from_point).orthogonal().normalized()
	for i in 3:
		var offset := side * size_px * (i - 1) * 0.36
		var width := size_px * (0.2 if i == 1 else 0.1) * fade
		var c := Color(color if i == 1 else Color.WHITE, 0.6 * fade)
		draw_colored_polygon(PackedVector2Array([from_point + offset, to_point + offset + side * maxf(width, 0.5), to_point + offset - side * maxf(width, 0.5)]), c)


func _draw_beam() -> void:
	var reach := clampf(progress * 3.0, 0.0, 1.0)
	var fade := _fade(0.6)
	var tip := from_point.lerp(to_point, reach)
	var width := size_px * 0.4 * (1.0 + 0.15 * sin(progress * 60.0))
	draw_line(from_point, tip, Color(color, 0.3 * fade), width * 2.6, true)
	draw_line(from_point, tip, Color(color, 0.95 * fade), width, true)
	draw_line(from_point, tip, Color(1, 1, 1, fade), width * 0.4, true)
	for i in 4:
		var t := fposmod(progress * 3.0 + i / 4.0, 1.0) * reach
		var p := from_point.lerp(to_point, t)
		draw_arc(p, width * 1.0, 0.0, TAU, 20, Color.from_hsv(fposmod(t + i * 0.25, 1.0), 0.7, 1.0, fade), width * 0.25, true)
	draw_circle(from_point, width * (1.2 - progress * 0.6) * fade, Color(1, 1, 1, fade))


func _draw_slash() -> void:
	var sweep := clampf(progress * 2.0, 0.0, 1.0)
	var fade := _fade(0.45)
	var start := -2.4 + angle
	var end := start + 2.8 * sweep
	var r := size_px
	for i in 4:
		var w := r * (0.24 - i * 0.05)
		draw_arc(to_point, r * (1.0 - i * 0.07), start, end, 28, Color(color.lerp(Color.WHITE, i * 0.3), fade * (1.0 - i * 0.15)), w, true)
	# Sparks flying off the end of the slash.
	for i in 6:
		var a := end + (_rand(i, 3) - 0.5) * 1.2
		var d := r * (1.0 + progress * 1.2 * (0.5 + _rand(i, 4)))
		draw_circle(to_point + Vector2.from_angle(a) * d, r * 0.06 * fade, Color(1, 0.95, 0.6, fade))


func _draw_sparkles() -> void:
	var fade := _fade(0.8)
	for i in 9:
		var t := clampf(progress * 1.3 - i * 0.04, 0.0, 1.0)
		var p := from_point.lerp(to_point, t) + Vector2(sin(t * 9.0 + i), cos(t * 7.0 + i * 2.0)) * size_px * 0.4
		_star(p, size_px * (0.18 + 0.06 * (i % 3)), Color.from_hsv(fposmod(i * 0.13, 1.0), 0.6, 1.0, fade))


func _draw_burst() -> void:
	var pop := clampf(progress * 5.0, 0.0, 1.0)
	var fade := _fade(0.75)
	var r := size_px * (0.5 + 0.6 * pop)
	var points := PackedVector2Array()
	for i in 16:
		var rr := r if i % 2 == 0 else r * 0.6
		var a := i * TAU / 16.0 + 0.2
		points.append(to_point + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(points, Color(color, fade))
	points.append(points[0])
	draw_polyline(points, Color(Palette.TEXT_DARK, fade), maxf(2.0, size_px * 0.06), true)
	# Capture effects are purely visual; never render KO/capture words over the board.


func _draw_confetti() -> void:
	var fade := _fade(0.7)
	for i in 24:
		var a := i * TAU / 24.0 + i * 0.37
		var speed := 0.6 + _rand(i, 1) * 0.8
		var p := to_point + Vector2(cos(a), sin(a) - 0.5) * size_px * 1.8 * progress * speed + Vector2(0, size_px * 1.4 * progress * progress)
		var c := Color(Palette.seat_color(i % 4), fade) if i % 3 != 0 else Color(Palette.ACCENT, fade)
		draw_set_transform(p, progress * 10.0 + i, Vector2.ONE)
		draw_rect(Rect2(Vector2(-size_px * 0.07, -size_px * 0.04), Vector2(size_px * 0.14, size_px * 0.08)), c)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_poof() -> void:
	var fade := 1.0 - clampf(progress, 0.0, 1.0)
	for i in 8:
		var a := i * TAU / 8.0
		var p := to_point + Vector2(cos(a), sin(a)) * size_px * 0.6 * progress
		draw_circle(p, size_px * (0.28 + 0.25 * progress), Color(0.95, 0.95, 1.0, 0.85 * fade))


func _draw_charge() -> void:
	# Energy gathering at a point: particles spiral in, a glow grows.
	var glow := size_px * 0.45 * progress
	draw_circle(to_point, glow * 1.8, Color(color, 0.25 * progress))
	draw_circle(to_point, glow, Color(color, 0.6 * progress))
	draw_circle(to_point, glow * 0.45, Color(1, 1, 1, progress))
	for i in 10:
		var a := i * TAU / 10.0 + progress * 6.0
		var d := size_px * 1.6 * (1.0 - fposmod(progress * 1.5 + _rand(i, 2), 1.0))
		draw_circle(to_point + Vector2.from_angle(a) * d, size_px * 0.06, Color(color.lightened(0.4), 0.9))


func _draw_flash() -> void:
	var fade := 1.0 - progress
	draw_circle(to_point, size_px * (0.4 + 1.6 * progress), Color(1, 1, 1, 0.85 * fade))


func _draw_shockwave() -> void:
	var fade := 1.0 - progress
	var r := size_px * (0.2 + 2.2 * progress)
	draw_arc(to_point, r, 0.0, TAU, 48, Color(color, fade), size_px * 0.18 * fade + 1.0, true)
	draw_arc(to_point, r * 0.75, 0.0, TAU, 40, Color(1, 1, 1, 0.6 * fade), size_px * 0.08 * fade + 1.0, true)


func _draw_debris() -> void:
	# Small impact fragments thrown out with gravity.
	var fade := _fade(0.65)
	for i in 14:
		var a := -PI + _rand(i, 5) * PI
		var speed := size_px * (1.2 + _rand(i, 6) * 1.8)
		var p := to_point + Vector2.from_angle(a) * speed * progress + Vector2(0, size_px * 2.5 * progress * progress)
		draw_set_transform(p, progress * 12.0 + i, Vector2.ONE)
		var shard := size_px * (0.08 + _rand(i, 7) * 0.07)
		draw_colored_polygon(PackedVector2Array([Vector2(-shard, -shard * 0.5), Vector2(shard, 0), Vector2(-shard * 0.2, shard)]), Color(color.darkened(_rand(i, 7) * 0.4), fade))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_speedlines() -> void:
	var fade := 1.0 - progress
	for i in 12:
		var a := i * TAU / 12.0 + _rand(i, 8) * 0.3
		var inner := size_px * (1.2 + _rand(i, 9) * 0.6)
		var outer := inner + size_px * (1.0 + _rand(i, 10))
		draw_line(to_point + Vector2.from_angle(a) * inner, to_point + Vector2.from_angle(a) * outer, Color(1, 1, 1, 0.7 * fade), size_px * 0.05, true)


func _draw_dust() -> void:
	var fade := 1.0 - progress
	for i in 6:
		var side := -1.0 if i % 2 == 0 else 1.0
		var p := to_point + Vector2(side * size_px * (0.3 + progress * (0.6 + _rand(i, 11))), -size_px * 0.2 * progress * _rand(i, 12))
		draw_circle(p, size_px * (0.12 + 0.18 * progress), Color(0.9, 0.85, 0.75, 0.7 * fade))


func _star(centre: Vector2, outer: float, c: Color) -> void:
	var points := PackedVector2Array()
	for i in 10:
		var rr := outer if i % 2 == 0 else outer * 0.45
		var a := -PI / 2.0 + i * PI / 5.0
		points.append(centre + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(points, c)


## Brief arcade-style red splatter: round droplets and a soft impact stain.
## It fades quickly and contains no realistic injury detail.
func _draw_blood_splatter() -> void:
	var fade := 1.0 - clampf(progress, 0.0, 1.0)
	var spread := size_px * (0.25 + progress * 1.15)
	var stain := Color(color, 0.48 * fade)
	draw_circle(to_point, size_px * (0.22 + progress * 0.12), stain)
	for i in 13:
		var a := TAU * float(i) / 13.0 + _rand(i, 21) * 0.35
		var distance := spread * (0.55 + _rand(i, 22) * 0.75)
		var p := to_point + Vector2.from_angle(a) * distance
		var radius := size_px * (0.035 + _rand(i, 23) * 0.055) * (1.0 - progress * 0.25)
		draw_circle(p, radius, Color(color.lightened(0.08), 0.88 * fade))
		if i % 3 == 0:
			var tail := p + Vector2.from_angle(a) * radius * 2.8
			draw_line(p, tail, Color(color, 0.72 * fade), maxf(1.0, radius * 0.55), true)


## A rifle bullet: a short bright streak from the muzzle to the target, leaving a
## faint vapour trail that lingers a moment longer.
func _draw_tracer() -> void:
	var head_t := clampf(progress * 3.0, 0.0, 1.0)
	var tail_t := clampf(progress * 3.0 - 0.45, 0.0, 1.0)
	var head := from_point.lerp(to_point, head_t)
	var tail := from_point.lerp(to_point, tail_t)
	var trail := 1.0 - clampf(progress, 0.0, 1.0)
	draw_line(from_point, head, Color(0.85, 0.85, 0.9, 0.22 * trail), size_px * 0.12, true)
	if head_t > tail_t:
		var streak := _fade(0.5)
		draw_line(tail, head, Color(1.0, 0.8, 0.35, 0.8 * streak), size_px * 0.07, true)
		draw_line(tail.lerp(head, 0.5), head, Color(1, 1, 0.9, streak), size_px * 0.035, true)


## Muzzle blast: a short star-shaped flash along the barrel and to the sides of the brake.
func _draw_muzzle_flash() -> void:
	var fade := 1.0 - clampf(progress * 1.6, 0.0, 1.0)
	if fade <= 0.0:
		return
	var dir := (to_point - from_point).normalized()
	var side := dir.orthogonal()
	var length := size_px * (0.9 + 0.3 * _rand(1, 30))
	var width := size_px * 0.22
	draw_colored_polygon(PackedVector2Array([from_point + side * width, from_point + dir * length, from_point - side * width]), Color(1.0, 0.62, 0.15, 0.9 * fade))
	draw_colored_polygon(PackedVector2Array([from_point + side * width * 0.5, from_point + dir * length * 0.65, from_point - side * width * 0.5]), Color(1.0, 0.95, 0.7, fade))
	for s: float in [-1.0, 1.0]:
		var tip: Vector2 = from_point + (side * s * 0.8 + dir * 0.2).normalized() * size_px * 0.45
		draw_colored_polygon(PackedVector2Array([from_point + dir * width * 0.4, tip, from_point - dir * width * 0.2]), Color(1.0, 0.7, 0.25, 0.8 * fade))
	draw_circle(from_point, width * 0.9, Color(1, 1, 0.85, fade))


## Grey gun smoke drifting out of the muzzle and rising.
func _draw_smoke() -> void:
	var dir := (to_point - from_point).normalized()
	for i in 6:
		var t := clampf(progress * 1.2 - i * 0.05, 0.0, 1.0)
		if t <= 0.0:
			continue
		var drift := dir * size_px * (0.3 + 1.1 * t * (0.6 + _rand(i, 31) * 0.6)) + Vector2(0, -size_px * 0.9 * t * (0.5 + _rand(i, 32)))
		var r := size_px * (0.12 + 0.32 * t)
		draw_circle(from_point + drift, r, Color(0.72, 0.72, 0.75, 0.42 * (1.0 - t)))


## A brass shell case thrown out of the rifle, tumbling and falling.
func _draw_casing() -> void:
	var fade := _fade(0.8)
	var dir := (to_point - from_point).normalized()
	var p := from_point + dir * size_px * 1.4 * progress + Vector2(0, -size_px * 2.2 * progress + size_px * 4.5 * progress * progress)
	draw_set_transform(p, progress * 16.0, Vector2.ONE)
	var l := size_px * 0.16
	draw_rect(Rect2(Vector2(-l, -l * 0.3), Vector2(l * 2.0, l * 0.6)), Color(0.85, 0.64, 0.25, fade))
	draw_rect(Rect2(Vector2(l * 0.6, -l * 0.3), Vector2(l * 0.4, l * 0.6)), Color(0.62, 0.45, 0.16, fade))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Sunlight catching the scope lens while aiming.
func _draw_glint() -> void:
	var s := sin(clampf(progress, 0.0, 1.0) * PI)
	var r := size_px * s
	if r <= 0.5:
		return
	draw_circle(to_point, r * 0.35, Color(1, 1, 1, 0.5 * s))
	draw_line(to_point - Vector2(r, 0), to_point + Vector2(r, 0), Color(1, 1, 1, 0.9 * s), maxf(1.0, r * 0.12), true)
	draw_line(to_point - Vector2(0, r * 0.6), to_point + Vector2(0, r * 0.6), Color(1, 1, 1, 0.8 * s), maxf(1.0, r * 0.1), true)


## A big sneeze: puffs of air bursting from the mouth and swirling wind lines
## rushing past the opponent. Just air, nothing wet.
func _draw_gust() -> void:
	var dir := (to_point - from_point).normalized()
	var side := dir.orthogonal()
	var reach := from_point.distance_to(to_point) * 1.6
	var fade := _fade(0.55)
	for i in 5:
		var t := clampf(progress * 2.2 - i * 0.06, 0.0, 1.0)
		var p := from_point + dir * size_px * (0.2 + 0.8 * t) + side * size_px * 0.3 * (_rand(i, 40) - 0.5)
		draw_circle(p, size_px * (0.1 + 0.22 * t), Color(0.96, 0.98, 1.0, 0.75 * fade * (1.0 - t * 0.5)))
	for i in 7:
		var lane := (float(i) / 6.0 - 0.5) * size_px * 1.3
		var head := clampf(progress * 1.8 - _rand(i, 41) * 0.25, 0.0, 1.0)
		var tail := clampf(head - 0.35, 0.0, 1.0)
		if head <= tail:
			continue
		var a := from_point + dir * reach * tail + side * lane * (0.3 + tail)
		var b := from_point + dir * reach * head + side * lane * (0.3 + head)
		var c := Color(0.85, 0.93, 1.0, 0.85 * fade)
		draw_line(a, b, c, maxf(1.5, size_px * 0.05), true)
		# A curl at the head of each wind line.
		draw_arc(b + side * size_px * 0.08, size_px * 0.08, 0.0, PI * 1.4, 10, c, maxf(1.0, size_px * 0.04), true)


## Leaves blown along with the opponent, fluttering from `from_point` to `to_point`.
func _draw_leaves() -> void:
	var fade := _fade(0.85)
	for i in 6:
		var t := clampf(progress * 1.15 - i * 0.03, 0.0, 1.0)
		var p := from_point.lerp(to_point, t) + Vector2(0, -sin(t * PI) * size_px * 1.4)
		p += Vector2(sin(t * TAU * 2.0 + i * 1.7), cos(t * TAU * 1.5 + i)) * size_px * (0.35 + 0.1 * (i % 3))
		var leaf_color := Color("7cc242") if i % 3 != 0 else Color("e8b33a")
		draw_set_transform(p, sin(t * TAU * 2.5 + i) * 1.2 + i, Vector2.ONE)
		var l := size_px * 0.14
		draw_colored_polygon(PackedVector2Array([Vector2(-l, 0), Vector2(-l * 0.3, -l * 0.5), Vector2(l, 0), Vector2(-l * 0.3, l * 0.5)]), Color(leaf_color, fade))
		draw_line(Vector2(-l, 0), Vector2(l, 0), Color(leaf_color.darkened(0.35), fade), maxf(1.0, l * 0.12), true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Direction the tiny cannon points: up at 45 degrees, towards `toward`.
static func cannon_aim(from: Vector2, toward: Vector2) -> Vector2:
	var sx := 1.0 if toward.x >= from.x else -1.0
	return Vector2(sx, -1.0).normalized()


## Where a pawn comes out of the cannon standing at `from` and aimed at `toward`.
static func cannon_muzzle(from: Vector2, toward: Vector2, p_size: float) -> Vector2:
	return from + Vector2(0, -p_size * 0.28) + cannon_aim(from, toward) * p_size * 0.62


## A tiny cartoon cannon on two wheels. It pops in, shoots, kicks back and poofs away.
func _draw_cannon() -> void:
	var appear := clampf(progress / 0.08, 0.0, 1.0)
	var pop := 1.0 + 0.25 * sin(appear * PI)
	var fade := _fade(0.88)
	var aim := cannon_aim(from_point, to_point)
	var pivot := from_point + Vector2(0, -size_px * 0.28)
	var s := size_px * appear * pop
	var back := -aim * s * 0.12 * recoil
	draw_set_transform(pivot + back, aim.angle() + wobble, Vector2.ONE)
	var dark := Color(0.2, 0.22, 0.27, fade)
	var light := Color(0.4, 0.43, 0.5, fade)
	draw_rect(Rect2(Vector2(-s * 0.3, -s * 0.17), Vector2(s * 0.92, s * 0.34)), dark)
	draw_rect(Rect2(Vector2(-s * 0.3, -s * 0.16), Vector2(s * 0.92, s * 0.07)), light)
	draw_rect(Rect2(Vector2(s * 0.52, -s * 0.21), Vector2(s * 0.12, s * 0.42)), Color(0.85, 0.65, 0.2, fade))
	draw_circle(Vector2(-s * 0.3, 0), s * 0.17, dark)
	draw_circle(Vector2(s * 0.64, 0), s * 0.1, Color(0.05, 0.05, 0.07, fade))
	# The fuse at the back, sparkling once it is lit.
	var fuse_end := Vector2(-s * 0.42, -s * 0.2)
	draw_line(Vector2(-s * 0.32, -s * 0.12), fuse_end, Color(0.6, 0.45, 0.25, fade), maxf(1.0, s * 0.04), true)
	if fuse > 0.0:
		for i in 5:
			var a := i * TAU / 5.0 + progress * 40.0
			draw_line(fuse_end, fuse_end + Vector2.from_angle(a) * s * (0.08 + 0.05 * _rand(i, int(progress * 60.0))), Color(1.0, 0.85, 0.3, fade), maxf(1.0, s * 0.025), true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Wheel and carriage stay flat on the ground.
	var wheel := from_point + Vector2(-aim.x * s * 0.08, -s * 0.12) + back * 0.3
	draw_colored_polygon(PackedVector2Array([wheel + Vector2(-s * 0.32, s * 0.1), wheel + Vector2(0, -s * 0.16), wheel + Vector2(s * 0.32, s * 0.1)]), Color(0.55, 0.36, 0.2, fade))
	draw_circle(wheel, s * 0.15, Color(0.45, 0.28, 0.15, fade))
	draw_arc(wheel, s * 0.15, 0.0, TAU, 16, Color(0.25, 0.15, 0.08, fade), maxf(1.0, s * 0.04), true)
	for i in 4:
		var a := i * PI / 4.0 + recoil * 2.0
		draw_line(wheel - Vector2.from_angle(a) * s * 0.14, wheel + Vector2.from_angle(a) * s * 0.14, Color(0.25, 0.15, 0.08, fade), maxf(1.0, s * 0.025), true)


## A cartoon anvil dropping from the sky. 0-0.35 falls (its shadow grows on the
## ground), 0.35-0.8 sits on the flattened opponent, then tips off and fades.
func _draw_anvil() -> void:
	var drop := clampf(progress / 0.35, 0.0, 1.0)
	var fall := drop * drop
	var w := size_px
	# Shadow on the ground, darker as the anvil gets close.
	if progress < 0.8:
		var shadow_alpha := 0.15 + 0.3 * fall
		draw_set_transform(to_point + Vector2(0, w * 0.06), 0.0, Vector2(1.0, 0.28))
		draw_circle(Vector2.ZERO, w * (0.25 + 0.3 * fall), Color(0, 0, 0, shadow_alpha))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var bottom := from_point.lerp(to_point, fall)
	var tip := 0.0
	var fade := 1.0
	if progress > 0.8:
		var u := (progress - 0.8) / 0.2
		tip = u * 0.9
		bottom += Vector2(w * 0.6 * u, w * 0.3 * u * u)
		fade = 1.0 - u
	# Speed lines above it while it falls.
	if drop < 1.0:
		for i in 3:
			var x := (float(i) - 1.0) * w * 0.3
			draw_line(bottom + Vector2(x, -w * 0.7), bottom + Vector2(x, -w * (1.2 + 0.4 * _rand(i, 50))), Color(1, 1, 1, 0.7), maxf(1.0, w * 0.03), true)
	draw_set_transform(bottom, tip, Vector2.ONE)
	var body := Color(0.24, 0.25, 0.3, fade)
	var edge := Color(0.55, 0.57, 0.64, fade)
	var shape := PackedVector2Array([
		Vector2(-w * 0.32, 0), Vector2(w * 0.32, 0), Vector2(w * 0.22, -w * 0.12), Vector2(w * 0.14, -w * 0.14),
		Vector2(w * 0.16, -w * 0.3), Vector2(w * 0.38, -w * 0.32), Vector2(w * 0.5, -w * 0.4), Vector2(w * 0.36, -w * 0.46),
		Vector2(-w * 0.36, -w * 0.46), Vector2(-w * 0.36, -w * 0.32), Vector2(-w * 0.16, -w * 0.3), Vector2(-w * 0.14, -w * 0.14),
		Vector2(-w * 0.22, -w * 0.12),
	])
	draw_colored_polygon(shape, body)
	draw_line(Vector2(-w * 0.36, -w * 0.45), Vector2(w * 0.36, -w * 0.45), edge, maxf(1.0, w * 0.035), true)
	var outline := shape.duplicate()
	outline.append(shape[0])
	draw_polyline(outline, Color(0.08, 0.08, 0.1, fade), maxf(1.0, w * 0.025), true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Laughing marks around a giggling head: bouncing curved lines and tears of joy.
func _draw_laugh() -> void:
	var fade := _fade(0.8)
	for i in 3:
		var bounce := sin(progress * 40.0 + i * 1.3) * size_px * 0.05
		for s: float in [-1.0, 1.0]:
			var p := to_point + Vector2(s * size_px * (0.55 + i * 0.12), -size_px * (0.25 - i * 0.22) + bounce)
			var start := -PI * 0.35 if s > 0.0 else PI * 0.65
			draw_arc(p, size_px * 0.12, start, start + PI * 0.7, 8, Color(Palette.TEXT_DARK, 0.75 * fade), maxf(1.0, size_px * 0.04), true)
	for i in 4:
		var t := fposmod(progress * 2.5 + i * 0.25, 1.0)
		var s := -1.0 if i % 2 == 0 else 1.0
		var p := to_point + Vector2(s * size_px * (0.3 + t * 0.6), -size_px * 0.05 - sin(t * PI) * size_px * 0.35)
		draw_circle(p, size_px * 0.05 * (1.0 - t * 0.5), Color(0.56, 0.83, 1.0, 0.9 * fade))
