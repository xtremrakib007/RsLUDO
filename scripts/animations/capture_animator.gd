class_name CaptureAnimator
extends RefCounted
## Plays the capture sequence when the rules report PAWN_CAPTURED (and only then).
## Everything happens on the board at its normal size; the board is never zoomed.
##   1. The two pawns square up: the sniper backs off to take aim, the kicker backs
##      off for a run-up, the sword and hammer fighters stay close.
##   2. The attack, each with its own sounds:
##      sniper: shoulder the rifle, aim (the scope catches the light), fire with a
##        muzzle flash, recoil, a bullet streak and smoke, then work the bolt and
##        eject the empty case;
##      kick: a run-up and a flying kick that sends the opponent off the square;
##      sword: three quick cuts; hammer: a wind-up and a heavy blow.
##   3. The opponent is knocked back, lands, and fades back to its base.
## celebrate() is the attacker's happy jump afterwards. Stylized action, not gore.

enum Style { SNIPER, SWORD, HAMMER, KICK }

const STYLE_NAMES := ["Sniper", "Sword", "Hammer", "Kick"]
## Where the attacker stands before attacking, in squares from the opponent.
const STAND_OFF := [2.6, 0.9, 0.9, 1.8]
## How far (x) and how high (y) the opponent is knocked, in squares.
const KNOCKBACK := [Vector2(0.7, 0.5), Vector2(1.1, 1.2), Vector2(1.25, 1.5), Vector2(1.9, 1.8)]


## A random style, never the same one twice in a row.
static func pick_style(rng: RandomNumberGenerator, previous: int = -1) -> int:
	var style := rng.randi_range(0, Style.size() - 1)
	if style == previous:
		style = (style + 1 + rng.randi_range(0, Style.size() - 2)) % Style.size()
	return style


static func impact_sound_for(style: int) -> String:
	return STYLE_NAMES[clampi(style, 0, STYLE_NAMES.size() - 1)]


## What the attacker holds. The kick needs nothing in the hands.
static func prop_for(style: int) -> int:
	match style:
		Style.SNIPER:
			return PawnToken.Prop.SNIPER
		Style.SWORD:
			return PawnToken.Prop.SWORD
		Style.HAMMER:
			return PawnToken.Prop.HAMMER
	return PawnToken.Prop.NONE


## `home` is where the opponent lands (its base slot), in the host's coordinates.
static func play(host: Control, attacker: PawnToken, victim: PawnToken, style: int, cell: float, home: Vector2) -> void:
	AudioManager.play_capture()
	var centre := victim.position
	var normal_radius := cell * 0.52
	var big := cell * 0.72
	# Attack from the side with more room, so the whole fight stays on the board.
	var dir := 1.0 if centre.x <= host.size.x * 0.5 else -1.0
	var stand := centre - Vector2(dir * cell * STAND_OFF[style], 0)
	stand.x = clampf(stand.x, cell * 0.6, maxf(cell * 0.6, host.size.x - cell * 0.6))
	attacker.z_index = 5
	victim.z_index = 5
	# Draw the board above the rest of the screen, so a pawn knocked near the edge stays visible.
	host.z_index = 10
	attacker.facing = dir
	victim.facing = -dir

	# 1. Square up.
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "position", stand, 0.32).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(victim, "position", centre + Vector2(dir * cell * 0.25, 0), 0.32).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "radius", big, 0.3).set_trans(Tween.TRANS_SINE)
	tween.tween_property(victim, "radius", big, 0.3).set_trans(Tween.TRANS_SINE)
	await tween.finished
	var chest := victim.position + Vector2(0, -big * 0.1)

	# 2. The attack.
	match style:
		Style.SNIPER:
			await _sniper(host, attacker, victim, cell, chest)
		Style.KICK:
			await _kick(host, attacker, victim, cell)
		Style.SWORD:
			await _sword(host, attacker, victim, cell, chest)
		_:
			await _hammer(host, attacker, victim, cell, chest)

	# 3. Knockback: the opponent is thrown away from the attacker, spinning, and lands hard.
	var knock: Vector2 = KNOCKBACK[style]
	victim.knocked_out = true
	victim.dizzy = true
	var fall_base := victim.position
	var away := 1.0 if fall_base.x >= attacker.position.x else -1.0
	victim.fly_start = fall_base
	victim.fly_end = fall_base + Vector2(away * cell * knock.x, -cell * 0.12)
	victim.fly_end.x = clampf(victim.fly_end.x, cell * 0.5, maxf(cell * 0.5, host.size.x - cell * 0.5))
	victim.fly_height = cell * knock.y
	if style == Style.SNIPER:
		tween = host.create_tween()
		tween.tween_property(attacker, "arm_raise", 0.45, 0.3).set_trans(Tween.TRANS_SINE)
	else:
		AudioManager.play_capture_whoosh(0.85)
		tween = host.create_tween()
		tween.tween_property(attacker, "squash", Vector2(1.12, 0.88), 0.1)
		tween.tween_property(attacker, "squash", Vector2.ONE, 0.18)
	var launch := host.create_tween()
	launch.tween_method(victim.set_fly, 0.0, 1.0, 0.45 + 0.13 * knock.x).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	launch.parallel().tween_property(victim, "scale", Vector2(1.06, 1.06), 0.3).set_trans(Tween.TRANS_SINE)
	await launch.finished
	victim.position = victim.fly_end
	victim.rotation = 0.0
	var landing := host.create_tween()
	landing.tween_property(victim, "rotation", PI * 0.49 * away, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	landing.parallel().tween_property(victim, "squash", Vector2(1.3, 0.62), 0.1)
	landing.tween_property(victim, "squash", Vector2(1.18, 0.8), 0.12)
	await landing.finished
	AudioManager.play_capture_fall()
	_effect(host, CaptureEffect.Kind.DUST, victim.position, victim.position, Color("e8d8b8"), cell, "", 0.55)
	_effect(host, CaptureEffect.Kind.BLOOD_SPLATTER, victim.position, victim.position, Color("b71c35"), cell * 0.9, "", 0.7)
	_shake(host, 0.01, 0.18)
	await host.get_tree().create_timer(0.6).timeout

	# Fade the defeated pawn out where it fell, put the weapon away, and walk back.
	tween = host.create_tween().set_parallel()
	tween.tween_property(victim, "modulate:a", 0.0, 0.28).set_trans(Tween.TRANS_SINE)
	tween.tween_property(victim, "scale", Vector2(0.72, 0.72), 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "prop_scale", 0.0, 0.25)
	tween.tween_property(attacker, "arm_raise", 0.0, 0.25)
	tween.tween_property(attacker, "position", centre, 0.32).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "radius", normal_radius, 0.32).set_trans(Tween.TRANS_SINE)
	await tween.finished
	victim.position = home
	victim.rotation = 0.0
	victim.radius = normal_radius
	victim.squash = Vector2.ONE
	victim.dizzy = false
	victim.knocked_out = false
	victim.z_index = 0
	victim.scale = Vector2(0.72, 0.72)
	victim.modulate = Color(1, 1, 1, 0)
	attacker.z_index = 0
	host.rotation = 0.0
	host.z_index = 0
	tween = host.create_tween().set_parallel()
	tween.tween_property(victim, "modulate:a", 1.0, 0.24)
	tween.tween_property(victim, "scale", Vector2.ONE, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await tween.finished
	reset_pose(attacker)


## Shoulder the rifle, aim, fire with recoil, then work the bolt.
static func _sniper(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	attacker.prop = PawnToken.Prop.SNIPER
	attacker.prop_scale = 0.0
	attacker.prop_angle = 0.0
	AudioManager.play_capture_bolt()
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_raise", 1.0, 0.3).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "prop_scale", 1.0, 0.22).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "squash", Vector2(1.05, 0.92), 0.3).set_trans(Tween.TRANS_SINE)
	await tween.finished
	var aim := _aim_angle(attacker, chest)
	tween = host.create_tween()
	tween.tween_property(attacker, "prop_angle", aim, 0.25).set_trans(Tween.TRANS_SINE)
	await tween.finished
	# Hold the breath: a slight sway while the scope catches the light.
	var scope := attacker.hand_position().lerp(attacker.muzzle_position(), 0.18) + Vector2(0, -attacker.radius * 0.24)
	_effect(host, CaptureEffect.Kind.GLINT, scope, scope, Color.WHITE, cell * 0.38, "", 0.55)
	tween = host.create_tween()
	tween.tween_property(attacker, "prop_angle", aim - 0.025, 0.22).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "prop_angle", aim, 0.22).set_trans(Tween.TRANS_SINE)
	await tween.finished

	# Fire.
	var muzzle := attacker.muzzle_position()
	AudioManager.play_capture_impact("Sniper")
	_effect(host, CaptureEffect.Kind.MUZZLE_FLASH, muzzle, chest, Color.WHITE, cell * 0.55, "", 0.12)
	_effect(host, CaptureEffect.Kind.TRACER, muzzle, chest, Color.WHITE, cell, "", 0.35)
	_effect(host, CaptureEffect.Kind.SMOKE, muzzle, chest, Color.WHITE, cell * 0.55, "", 1.2)
	var rest := attacker.position
	var recoil := host.create_tween()
	recoil.tween_property(attacker, "prop_angle", aim - 0.42, 0.05).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	recoil.parallel().tween_property(attacker, "position", rest - Vector2(attacker.facing * cell * 0.14, 0), 0.05)
	recoil.tween_property(attacker, "prop_angle", aim, 0.32).set_trans(Tween.TRANS_SINE)
	recoil.parallel().tween_property(attacker, "position", rest, 0.32).set_trans(Tween.TRANS_SINE)
	await host.get_tree().create_timer(0.05).timeout
	AudioManager.play_capture_hit()
	_impact(host, chest, Color("ffd27a"), cell, 0.6)
	victim.squash = Vector2(0.86, 1.1)
	await recoil.finished
	# Work the bolt: the empty case flies out backwards.
	AudioManager.play_capture_bolt()
	var port := attacker.hand_position() + Vector2(0, -attacker.radius * 0.08)
	_effect(host, CaptureEffect.Kind.CASING, port, port + Vector2(-attacker.facing, -0.4), Color.WHITE, cell * 0.5, "", 0.75)


## A run-up and a flying kick to the chest.
static func _kick(host: Control, attacker: PawnToken, victim: PawnToken, cell: float) -> void:
	var dir := attacker.facing
	var strike := victim.position - Vector2(dir * cell * 0.62, 0)
	var tween := host.create_tween()
	tween.tween_property(attacker, "squash", Vector2(1.1, 0.86), 0.14).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "squash", Vector2.ONE, 0.06)
	await tween.finished
	AudioManager.play_capture_whoosh(1.0)
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "position", strike, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "lift", cell * 0.28, 0.24).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "kick", 1.0, 0.12).set_delay(0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await tween.finished
	var foot := attacker.kick_foot_position()
	AudioManager.play_capture_impact("Kick")
	_impact(host, foot, Color("ffe0a0"), cell, 0.55, false)
	_shake(host, 0.018, 0.22)
	victim.squash = Vector2(0.8, 1.12)
	# A short hold on contact, then the leg comes down while the opponent flies.
	tween = host.create_tween()
	tween.tween_interval(0.08)
	tween.tween_property(attacker, "kick", 0.0, 0.26).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "lift", 0.0, 0.26).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	await host.get_tree().create_timer(0.08).timeout


## Three quick cuts.
static func _sword(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	attacker.prop = PawnToken.Prop.SWORD
	attacker.prop_scale = 0.0
	attacker.prop_angle = 0.0
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_raise", 1.0, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "prop_scale", 1.0, 0.2).set_trans(Tween.TRANS_SINE)
	await tween.finished
	var rest := attacker.position
	tween = host.create_tween()
	tween.tween_property(attacker, "position", rest + Vector2(attacker.facing * cell * 0.3, 0), 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tween.finished
	for i in 3:
		tween = host.create_tween()
		var from_angle := -1.4 if i % 2 == 0 else 1.2
		tween.tween_property(attacker, "prop_angle", -from_angle, 0.1).from(from_angle).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		AudioManager.play_capture_whoosh(1.35 + i * 0.08)
		var slash := CaptureEffect.create(CaptureEffect.Kind.SLASH, chest, chest, Color("d8eeff"), cell * 0.85)
		slash.angle = i * 1.1
		_run(host, slash, 0.28)
		await tween.finished
		victim.squash = Vector2(0.9, 1.06) if i % 2 == 0 else Vector2(1.06, 0.92)
	AudioManager.play_capture_impact("Sword")
	_impact(host, chest, Color("ffe066"), cell, 0.7)
	tween = host.create_tween()
	tween.tween_property(attacker, "position", rest, 0.15)


## A wind-up overhead and one heavy blow.
static func _hammer(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	attacker.prop = PawnToken.Prop.HAMMER
	attacker.prop_scale = 0.0
	attacker.prop_angle = 0.0
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_raise", 1.0, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "prop_scale", 1.0, 0.2).set_trans(Tween.TRANS_SINE)
	await tween.finished
	tween = host.create_tween()
	tween.tween_property(attacker, "prop_angle", -2.3, 0.38).from(0.0).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "squash", Vector2(0.92, 1.1), 0.38)
	tween.tween_interval(0.08)
	await tween.finished
	AudioManager.play_capture_whoosh(0.7)
	tween = host.create_tween()
	tween.tween_property(attacker, "prop_angle", 1.0, 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(attacker, "squash", Vector2(1.12, 0.9), 0.08)
	await tween.finished
	attacker.squash = Vector2.ONE
	victim.squash = Vector2(1.5, 0.45)
	AudioManager.play_capture_impact("Hammer")
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, victim.position, victim.position, Color("ffcf70"), cell * 1.1, "", 0.5)
	_impact(host, chest, Color("ff9f43"), cell, 1.1, false)
	_shake(host, 0.022, 0.26)


## Rotation of the rifle in the hand that points the muzzle at `target`.
static func _aim_angle(attacker: PawnToken, target: Vector2) -> float:
	var d := target - attacker.hand_position()
	var local_angle := atan2(d.y, d.x * attacker.facing)
	# With the arm fully raised it points at -0.15 PI (see PawnToken._front_arm_angle).
	return clampf(local_angle + PI * 0.15, -0.6, 0.9)


## Impact: flash, shockwave, debris and a brief splatter. The caller plays the sound.
static func _impact(host: Control, at: Vector2, color: Color, cell: float, strength: float, splatter: bool = true) -> void:
	_effect(host, CaptureEffect.Kind.FLASH, at, at, Color.WHITE, cell * strength * 0.7, "", 0.18)
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, at, at, color, cell * strength, "", 0.4)
	_effect(host, CaptureEffect.Kind.DEBRIS, at, at, color, cell * strength, "", 0.75)
	if splatter:
		_effect(host, CaptureEffect.Kind.BLOOD_SPLATTER, at, at, Color("c6283d"), cell * strength, "", 0.65)


## Shakes the board by wobbling its rotation for a moment.
static func _shake(host: Control, amount: float, duration: float) -> void:
	var tween := host.create_tween()
	var steps := 6
	for i in steps:
		var fade := 1.0 - float(i) / steps
		tween.tween_property(host, "rotation", amount * fade * (1.0 if i % 2 == 0 else -1.0), duration / steps)
	tween.tween_property(host, "rotation", 0.0, duration / steps)


## A happy double jump with confetti.
static func celebrate(host: Node, pawn: PawnToken, cell: float) -> void:
	_effect(host, CaptureEffect.Kind.CONFETTI, pawn.position, pawn.position + Vector2(0, -cell * 0.8), Color.WHITE, cell, "", 1.0)
	var tween := host.create_tween()
	for i in 2:
		tween.tween_property(pawn, "arm_raise", 1.0, 0.08)
		tween.parallel().tween_property(pawn, "lift", cell * 0.5, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(pawn, "lift", 0.0, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.parallel().tween_property(pawn, "squash", Vector2(1.15, 0.85), 0.07).set_delay(0.07)
		tween.tween_property(pawn, "squash", Vector2.ONE, 0.08)
	tween.tween_property(pawn, "arm_raise", 0.0, 0.12)
	await tween.finished
	pawn.lift = 0.0
	pawn.z_index = 0


## Clears every capture-only pose, so nothing is left in the pawn's hand.
static func reset_pose(pawn: PawnToken) -> void:
	pawn.prop = PawnToken.Prop.NONE
	pawn.prop_scale = 1.0
	pawn.prop_angle = 0.0
	pawn.arm_raise = 0.0
	pawn.kick = 0.0
	pawn.lift = 0.0
	pawn.squash = Vector2.ONE


static func _effect(host: Node, kind: int, from: Vector2, to: Vector2, color: Color, size_px: float, text: String, duration: float) -> void:
	await _run(host, CaptureEffect.create(kind, from, to, color, size_px, text), duration)


## Adds an effect to the board, runs it, and frees it when done.
static func _run(host: Node, effect: CaptureEffect, duration: float) -> void:
	host.add_child(effect)
	var tween := host.create_tween()
	tween.tween_property(effect, "progress", 1.0, duration)
	tween.tween_callback(effect.queue_free)
	await tween.finished
