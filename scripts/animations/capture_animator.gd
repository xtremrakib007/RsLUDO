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
##      sword: three quick cuts;
##      hammer: held up to a dark sky, struck by lightning, then a thundering blow;
##      armor: a flying suit of armour hovers and fires an energy beam from its palm;
##      sky hero: up out of sight in a cape, then a dive fist first.
##   3. The opponent is knocked back, lands, and fades back to its base.
## celebrate() is the attacker's happy jump afterwards. Stylized action, not gore.
##
## Four funny captures send the opponent home their own way, with cartoon sounds
## and no splatter at all:
##   sneeze: a giant "ah-choo" blows the opponent off the board like a leaf;
##   cannon: the opponent is squeezed into a tiny cannon and fired home, landing head-first;
##   tickle: a feather makes the opponent laugh so hard it rolls home giggling;
##   anvil: an anvil drops from the sky, flattens the opponent like a pancake, and it
##     pops back up and wobbles home.

enum Style { SNIPER, SWORD, HAMMER, KICK, SNEEZE, CANNON, TICKLE, ANVIL, ARMOR, SKY_HERO }

const STYLE_NAMES := ["Sniper", "Sword", "Hammer", "Kick", "Sneeze", "Cannon", "Tickle", "Anvil", "Armor", "Sky Hero"]
## Where the attacker stands before attacking, in squares from the opponent.
const STAND_OFF := [2.6, 0.9, 0.9, 1.8, 1.1, 1.3, 0.85, 1.5, 2.3, 1.6]
## How far (x) and how high (y) the opponent is knocked, in squares (weapon styles only).
const KNOCKBACK := [Vector2(0.7, 0.5), Vector2(1.1, 1.2), Vector2(1.25, 1.5), Vector2(1.9, 1.8), Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2(1.7, 1.3), Vector2(2.1, 2.1)]
const ELECTRIC := Color("9fe0ff")


## The cartoon captures: the opponent goes home its own way and nothing red is shown.
static func is_funny(style: int) -> bool:
	return style >= Style.SNEEZE and style <= Style.ANVIL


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
		Style.TICKLE:
			return PawnToken.Prop.FEATHER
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

	if is_funny(style):
		match style:
			Style.SNEEZE:
				await _sneeze(host, attacker, victim, cell, home)
			Style.CANNON:
				await _cannon(host, attacker, victim, cell, home)
			Style.TICKLE:
				await _tickle(host, attacker, victim, cell, home)
			_:
				await _anvil(host, attacker, victim, cell, home)
		await _funny_finish(host, attacker, victim, centre, home, normal_radius)
		return

	# 2. The attack.
	match style:
		Style.SNIPER:
			await _sniper(host, attacker, victim, cell, chest)
		Style.KICK:
			await _kick(host, attacker, victim, cell)
		Style.SWORD:
			await _sword(host, attacker, victim, cell, chest)
		Style.ARMOR:
			await _armor(host, attacker, victim, cell, chest)
		Style.SKY_HERO:
			await _sky_hero(host, attacker, victim, cell, chest)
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
	match style:
		Style.HAMMER, Style.ARMOR:
			# Still crackling.
			_effect(host, CaptureEffect.Kind.ZAP, victim.position, victim.position, ELECTRIC, cell * 0.6, "", 0.5)
		Style.SKY_HERO:
			_effect(host, CaptureEffect.Kind.SHOCKWAVE, victim.position, victim.position, Color("ffe066"), cell * 0.6, "", 0.4)
		_:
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


## The hammer goes up, the sky darkens, lightning strikes it, and one thundering blow.
static func _hammer(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	attacker.prop = PawnToken.Prop.HAMMER
	attacker.prop_scale = 0.0
	attacker.prop_angle = 0.0
	var storm := CaptureEffect.create(CaptureEffect.Kind.STORM, Vector2.ZERO, host.size, Color.WHITE, cell * 1.3)
	storm.angle = attacker.position.x
	# Over the board, under the two fighters.
	storm.z_index = 4
	_run(host, storm, 1.9)
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_raise", 1.0, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "arm_aim", -PI * 0.33, 0.28).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "prop_scale", 1.4, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "squash", Vector2(0.95, 1.07), 0.28)
	victim.face = PawnToken.Face.WORRIED
	await tween.finished
	# The bolt comes down on the hammer and stays in it.
	var top := attacker.hand_position().lerp(attacker.muzzle_position(), 0.6)
	AudioManager.play_capture_thunder()
	_effect(host, CaptureEffect.Kind.LIGHTNING, Vector2(top.x + cell * 0.3, minf(0.0, top.y - cell * 2.0)), top, ELECTRIC, cell, "", 0.5)
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, top, top, ELECTRIC, cell * 0.5, "", 0.35)
	_shake(host, 0.01, 0.2)
	tween = host.create_tween()
	tween.tween_property(attacker, "prop_charge", 1.0, 0.12)
	tween.tween_interval(0.36)
	tween.tween_property(attacker, "arm_aim", -PI * 0.5, 0.12).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "prop_angle", -0.7, 0.12)
	await tween.finished
	AudioManager.play_capture_whoosh(0.7)
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_aim", PI * 0.12, 0.09).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "prop_angle", 0.35, 0.09).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "squash", Vector2(1.14, 0.88), 0.09)
	await tween.finished
	attacker.squash = Vector2.ONE
	victim.face = PawnToken.Face.NORMAL
	victim.squash = Vector2(1.5, 0.45)
	AudioManager.play_capture_impact("Hammer")
	var ground := victim.position + Vector2(0, victim.radius * 0.9)
	_effect(host, CaptureEffect.Kind.LIGHTNING, Vector2(chest.x - cell * 0.4, minf(0.0, chest.y - cell * 2.5)), chest, ELECTRIC, cell * 1.25, "", 0.4)
	_effect(host, CaptureEffect.Kind.ZAP, ground, ground, ELECTRIC, cell, "", 0.7)
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, ground, ground, Color("5fb8ff"), cell * 1.2, "", 0.5)
	_impact(host, chest, ELECTRIC, cell, 1.1, false)
	_electrify(host, victim)
	_shake(host, 0.024, 0.3)
	host.create_tween().tween_property(attacker, "prop_charge", 0.0, 0.5)


## The pawn glows electric blue for a moment.
static func _electrify(host: Control, pawn: PawnToken) -> void:
	pawn.self_modulate = Color(0.6, 1.5, 2.0)
	host.create_tween().tween_property(pawn, "self_modulate", Color.WHITE, 0.5)


## A suit of armour closes around the attacker, hovers on its jets and fires from the palm.
static func _armor(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	AudioManager.play_capture_bolt()
	attacker.costume = PawnToken.Costume.ARMOR
	var middle := attacker.position + Vector2(0, -attacker.radius * 0.3)
	_effect(host, CaptureEffect.Kind.FLASH, middle, middle, Color.WHITE, cell * 0.45, "", 0.2)
	_effect(host, CaptureEffect.Kind.GLINT, middle, middle, Color.WHITE, cell * 0.8, "", 0.35)
	var tween := host.create_tween()
	tween.tween_property(attacker, "squash", Vector2(1.14, 0.88), 0.1)
	tween.tween_property(attacker, "squash", Vector2.ONE, 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await tween.finished
	# Up on the jets.
	AudioManager.play_capture_whoosh(0.75)
	_effect(host, CaptureEffect.Kind.DUST, attacker.position + Vector2(0, attacker.radius * 0.9), attacker.position + Vector2(0, attacker.radius * 0.9), Color("e8d8b8"), cell * 0.8, "", 0.45)
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "lift", cell * 0.75, 0.28).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "arm_raise", 1.0, 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "arm_aim", PI * 0.15 + 0.28, 0.28).set_trans(Tween.TRANS_SINE)
	victim.face = PawnToken.Face.WORRIED
	await tween.finished
	# The palm lights up, then the beam (the sound charges for 0.35 s first).
	AudioManager.play_capture_impact("Armor")
	var palm := attacker.hand_position()
	_effect(host, CaptureEffect.Kind.CHARGE, palm, palm, PawnToken.ARMOR_GLOW, cell * 0.45, "", 0.35)
	await host.get_tree().create_timer(0.35).timeout
	victim.face = PawnToken.Face.NORMAL
	_effect(host, CaptureEffect.Kind.ENERGY_BEAM, palm, chest, PawnToken.ARMOR_GLOW, cell * 0.8, "", 0.45)
	_electrify(host, victim)
	_shake(host, 0.014, 0.3)
	var rest := attacker.position
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "position", rest - Vector2(attacker.facing * cell * 0.16, 0), 0.3).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "lean", -0.12, 0.3)
	tween.tween_property(victim, "squash", Vector2(0.8, 1.14), 0.3)
	tween.tween_property(victim, "position", victim.position + Vector2(attacker.facing * cell * 0.2, 0), 0.3)
	await tween.finished
	AudioManager.play_capture_hit()
	_impact(host, chest, PawnToken.ARMOR_GLOW, cell, 0.9, false)
	# Back down while the opponent flies.
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "lift", 0.0, 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "lean", 0.0, 0.3)


## A cape, a leap out of sight, and a dive fist first that breaks the sound barrier.
static func _sky_hero(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, chest: Vector2) -> void:
	var dir := attacker.facing
	attacker.costume = PawnToken.Costume.CAPE
	var middle := attacker.position + Vector2(0, -attacker.radius * 0.3)
	_effect(host, CaptureEffect.Kind.POOF, middle, middle, Color.WHITE, cell * 0.4, "", 0.3)
	AudioManager.play_capture_pop()
	var tween := host.create_tween()
	tween.tween_property(attacker, "squash", Vector2(1.18, 0.78), 0.18).set_trans(Tween.TRANS_SINE)
	await tween.finished
	# Straight up, one fist in front.
	AudioManager.play_capture_whoosh(0.8)
	var ground := attacker.position + Vector2(0, attacker.radius * 0.9)
	_effect(host, CaptureEffect.Kind.DUST, ground, ground, Color("e8d8b8"), cell, "", 0.5)
	_effect(host, CaptureEffect.Kind.TRAIL, ground, ground + Vector2(0, -cell * 3.0), Color("ffdc5a"), cell * 0.7, "", 0.45)
	attacker.arm_raise = 1.0
	attacker.arm_aim = -PI * 0.35
	attacker.squash = Vector2(0.88, 1.16)
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "lift", cell * 3.6, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "modulate:a", 0.0, 0.1).set_delay(0.2)
	victim.face = PawnToken.Face.WORRIED
	await tween.finished
	await host.get_tree().create_timer(0.16).timeout
	# The dive. The fist, two body lengths from the feet, meets the opponent's chest.
	var along := Vector2(dir * 0.8, 0.6)
	var tall := attacker.radius * 2.0
	var feet := chest - along * tall
	var floor_y := victim.position.y + attacker.radius * 0.95
	var from_x := feet.x - along.x * cell * 3.0
	attacker.squash = Vector2.ONE
	attacker.lean = PI * 0.5 + asin(along.y)
	attacker.position = Vector2(from_x, victim.position.y)
	attacker.lift = floor_y - (feet.y - along.y * cell * 3.0)
	AudioManager.play_capture_whoosh(1.2)
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "modulate:a", 1.0, 0.06)
	tween.tween_property(attacker, "position:x", feet.x, 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "lift", floor_y - feet.y, 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tween.finished
	victim.face = PawnToken.Face.NORMAL
	AudioManager.play_capture_impact("Sky Hero")
	_effect(host, CaptureEffect.Kind.TRAIL, feet - along * cell * 3.0, feet, Color("ffdc5a"), cell * 0.7, "", 0.4)
	_effect(host, CaptureEffect.Kind.SPEEDLINES, chest, chest, Color.WHITE, cell * 0.7, "", 0.3)
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, chest, chest, Color("ffe066"), cell * 1.4, "", 0.5)
	_impact(host, chest, Color("ffd27a"), cell, 0.8, false)
	_shake(host, 0.026, 0.3)
	victim.squash = Vector2(0.7, 1.2)
	# A short hold on contact, then the hero drops to its feet while the opponent flies.
	await host.get_tree().create_timer(0.09).timeout
	tween = host.create_tween().set_parallel()
	tween.tween_property(attacker, "lean", 0.0, 0.28).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "lift", 0.0, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(attacker, "position:x", chest.x - dir * cell * 0.8, 0.3).set_trans(Tween.TRANS_SINE)


## Ah... aah... ACHOO! The opponent is blown off the board and drifts home like a leaf.
static func _sneeze(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, home: Vector2) -> void:
	AudioManager.play_capture_impact("Sneeze")
	# Two breaths in, leaning further back each time (timed to the "ah... aah").
	attacker.face = PawnToken.Face.INHALE
	var tween := host.create_tween()
	tween.tween_property(attacker, "lean", -0.16, 0.22).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "squash", Vector2(0.96, 1.06), 0.22)
	tween.tween_property(attacker, "lean", -0.08, 0.08)
	tween.tween_property(attacker, "lean", -0.34, 0.34).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "squash", Vector2(0.92, 1.13), 0.34)
	tween.tween_interval(0.08)
	victim.face = PawnToken.Face.WORRIED
	await tween.finished
	# CHOO!
	attacker.face = PawnToken.Face.SNEEZE
	tween = host.create_tween()
	tween.tween_property(attacker, "lean", 0.38, 0.06).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(attacker, "squash", Vector2(1.16, 0.86), 0.06)
	await tween.finished
	_effect(host, CaptureEffect.Kind.GUST, attacker.mouth_position(), victim.head_position(), Color.WHITE, cell * 0.9, "", 0.75)
	_shake(host, 0.012, 0.2)
	victim.squash = Vector2(0.82, 1.12)
	victim.dizzy = true
	victim.face = PawnToken.Face.NORMAL
	await host.get_tree().create_timer(0.08).timeout
	# Blown away: up into the air, then fluttering side to side down to its base.
	AudioManager.play_capture_whistle(1.15)
	var start := victim.position
	var height := cell * 1.6
	var sway := cell * 0.45
	_effect(host, CaptureEffect.Kind.LEAVES, start, home, Color.WHITE, cell, "", 1.5)
	var flutter := func(t: float) -> void:
		var eased := t * t * (3.0 - 2.0 * t)
		victim.position = start.lerp(home, eased) + Vector2(sin(t * TAU * 2.0) * sway * (1.0 - t), -sin(t * PI) * height)
		victim.rotation = sin(t * TAU * 2.0) * 0.7 * (1.0 - t * 0.7)
		victim.squash = Vector2.ONE.lerp(Vector2(0.82, 1.12), 1.0 - t)
	tween = host.create_tween()
	tween.tween_method(flutter, 0.0, 1.0, 1.35)
	tween.parallel().tween_property(attacker, "lean", 0.0, 0.3).set_delay(0.15).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(attacker, "squash", Vector2.ONE, 0.3).set_delay(0.15)
	await host.get_tree().create_timer(0.35).timeout
	attacker.face = PawnToken.Face.NORMAL
	await tween.finished
	victim.position = home
	victim.rotation = 0.0
	AudioManager.play_pawn_land()
	_effect(host, CaptureEffect.Kind.DUST, home, home, Color("e8d8b8"), cell * 0.6, "", 0.4)
	tween = host.create_tween()
	tween.tween_property(victim, "squash", Vector2(1.12, 0.88), 0.08)
	tween.tween_property(victim, "squash", Vector2.ONE, 0.14).set_trans(Tween.TRANS_BACK)
	await tween.finished


## A tiny cannon pops up, the opponent is squeezed in, the fuse fizzes and BOOM:
## it flies home and lands head-first in its base, legs kicking, then flips upright.
static func _cannon(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, home: Vector2) -> void:
	var spot := victim.position + Vector2(0, victim.radius * 0.95)
	var cannon := CaptureEffect.create(CaptureEffect.Kind.CANNON, spot, home, Color.WHITE, cell * 0.95)
	cannon.z_index = 6
	var muzzle := CaptureEffect.cannon_muzzle(spot, home, cell * 0.95)
	AudioManager.play_capture_pop()
	_effect(host, CaptureEffect.Kind.POOF, spot, spot + Vector2(0, -cell * 0.2), Color.WHITE, cell * 0.5, "", 0.4)
	_run(host, cannon, 3.3)
	victim.face = PawnToken.Face.WORRIED
	var tween := host.create_tween()
	tween.tween_property(victim, "lift", cell * 0.3, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(attacker, "arm_raise", 1.0, 0.2).set_trans(Tween.TRANS_BACK)
	await tween.finished
	# Squeezed into the barrel.
	AudioManager.play_capture_squeak()
	var stand := attacker.position
	tween = host.create_tween().set_parallel()
	tween.tween_property(victim, "position", muzzle, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_property(victim, "scale", Vector2(0.3, 0.3), 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_property(victim, "rotation", PI * 0.75 * signf(home.x - spot.x), 0.3)
	tween.tween_property(victim, "lift", 0.0, 0.3)
	tween.tween_property(attacker, "position", attacker.position + Vector2(attacker.facing * cell * 0.3, 0), 0.15).set_trans(Tween.TRANS_QUAD)
	await tween.finished
	victim.visible = false
	victim.face = PawnToken.Face.NORMAL
	cannon.wobble = 0.0
	# The fuse fizzes (the cannon sound puts its BOOM 0.5 s in).
	AudioManager.play_capture_impact("Cannon")
	cannon.fuse = 1.0
	tween = host.create_tween()
	for i in 5:
		tween.tween_property(cannon, "wobble", 0.08 if i % 2 == 0 else -0.08, 0.09)
	tween.tween_property(cannon, "wobble", 0.0, 0.05)
	tween.parallel().tween_property(attacker, "arm_raise", 0.0, 0.2)
	tween.parallel().tween_property(attacker, "position", stand, 0.2)
	await tween.finished
	# BOOM.
	cannon.fuse = 0.0
	cannon.recoil = 1.0
	host.create_tween().tween_property(cannon, "recoil", 0.0, 0.4).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	var aim := CaptureEffect.cannon_aim(spot, home)
	_effect(host, CaptureEffect.Kind.MUZZLE_FLASH, muzzle, muzzle + aim * cell, Color.WHITE, cell * 0.6, "", 0.15)
	_effect(host, CaptureEffect.Kind.SMOKE, muzzle, muzzle + aim * cell, Color.WHITE, cell * 0.7, "", 1.1)
	_effect(host, CaptureEffect.Kind.POOF, muzzle, muzzle, Color.WHITE, cell * 0.45, "", 0.5)
	_shake(host, 0.02, 0.24)
	AudioManager.play_capture_whistle()
	victim.visible = true
	victim.knocked_out = true
	victim.scale = Vector2.ONE
	var land := home + Vector2(0, -victim.radius * 0.12)
	var height := cell * 2.2
	var turns := signf(home.x - spot.x)
	var flight := func(t: float) -> void:
		victim.position = muzzle.lerp(land, t) + Vector2(0, -sin(t * PI) * height)
		victim.rotation = turns * (PI * 0.75 + t * (TAU * 2.0 + PI * 0.25))
	tween = host.create_tween()
	tween.tween_method(flight, 0.0, 1.0, 0.85)
	await tween.finished
	# Head-first into the base.
	victim.position = land
	victim.rotation = PI
	victim.squash = Vector2(1.18, 0.8)
	AudioManager.play_capture_fall()
	AudioManager.play_capture_boing(1.2)
	_effect(host, CaptureEffect.Kind.DUST, home + Vector2(0, victim.radius), home, Color("e8d8b8"), cell * 0.6, "", 0.5)
	tween = host.create_tween()
	for i in 4:
		tween.tween_property(victim, "rotation", PI + (0.14 if i % 2 == 0 else -0.14), 0.09)
	tween.tween_property(victim, "rotation", PI, 0.06)
	tween.parallel().tween_property(victim, "squash", Vector2.ONE, 0.1)
	await tween.finished
	# Pop the right way up.
	victim.knocked_out = false
	victim.dizzy = true
	tween = host.create_tween().set_parallel()
	tween.tween_property(victim, "rotation", TAU, 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(victim, "position", home, 0.26).set_trans(Tween.TRANS_SINE)
	await tween.finished
	victim.rotation = 0.0


## A feather tickle: the opponent laughs so hard it falls over and rolls home giggling.
static func _tickle(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, home: Vector2) -> void:
	attacker.prop = PawnToken.Prop.FEATHER
	# In front of the opponent, so the feather is seen tickling it.
	attacker.z_index = 6
	attacker.prop_scale = 0.0
	attacker.prop_angle = 0.3
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "arm_raise", 0.75, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(attacker, "prop_scale", 1.0, 0.22).set_trans(Tween.TRANS_BACK)
	await tween.finished
	# Tickle tickle tickle.
	AudioManager.play_capture_impact("Tickle")
	victim.face = PawnToken.Face.LAUGH
	var laugh := CaptureEffect.create(CaptureEffect.Kind.LAUGH, victim.head_position(), victim.head_position(), Color.WHITE, victim.radius * 1.1)
	_run(host, laugh, 1.5)
	var rest := victim.position
	tween = host.create_tween()
	for i in 8:
		var up := i % 2 == 0
		tween.tween_property(attacker, "prop_angle", 0.55 if up else 0.05, 0.11).set_trans(Tween.TRANS_SINE)
		tween.parallel().tween_property(victim, "squash", Vector2(0.92, 1.08) if up else Vector2(1.08, 0.92), 0.11)
		tween.parallel().tween_property(victim, "rotation", 0.12 if up else -0.12, 0.11)
		tween.parallel().tween_property(victim, "position", rest + Vector2(0, -cell * (0.08 if up else 0.0)), 0.11)
		if i % 3 == 0:
			tween.tween_callback(AudioManager.play_capture_whoosh.bind(1.7))
	await tween.finished
	# Laughing so hard it falls over backwards.
	var away := signf(home.x - rest.x)
	if away == 0.0:
		away = 1.0
	tween = host.create_tween().set_parallel()
	tween.tween_property(victim, "rotation", away * PI * 0.5, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(victim, "position", rest, 0.22)
	tween.tween_property(victim, "squash", Vector2.ONE, 0.22)
	tween.tween_property(attacker, "prop_scale", 0.0, 0.25)
	tween.tween_property(attacker, "arm_raise", 0.0, 0.25)
	await tween.finished
	AudioManager.play_capture_fall()
	# ...and rolls all the way home, still giggling.
	AudioManager.play_capture_giggle(1.12)
	var turns := maxf(2.0, roundf(rest.distance_to(home) / (cell * 1.6)))
	var roll := func(t: float) -> void:
		victim.position = rest.lerp(home, t) + Vector2(0, -absf(sin(t * PI * turns)) * cell * 0.12)
		victim.rotation = away * (PI * 0.5 + t * (TAU * turns - PI * 0.5))
	tween = host.create_tween()
	tween.tween_method(roll, 0.0, 1.0, 1.15).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tween.finished
	victim.position = home
	victim.rotation = 0.0
	tween = host.create_tween()
	tween.tween_property(victim, "squash", Vector2(1.1, 0.9), 0.08)
	tween.tween_property(victim, "squash", Vector2.ONE, 0.12)
	await tween.finished
	victim.face = PawnToken.Face.NORMAL


## An anvil whistles down, flattens the opponent like a pancake, and it pops back
## up with a boing and wobbles home, dizzy.
static func _anvil(host: Control, attacker: PawnToken, victim: PawnToken, cell: float, home: Vector2) -> void:
	# The attacker points up at the sky; the opponent looks up, worried.
	var tween := host.create_tween()
	tween.tween_property(attacker, "arm_raise", 1.0, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await tween.finished
	victim.face = PawnToken.Face.WORRIED
	var ground := victim.position + Vector2(0, victim.radius * 0.45)
	var sky := Vector2(ground.x, minf(ground.y - cell * 5.0, -cell))
	AudioManager.play_capture_fall_whistle()
	var anvil := CaptureEffect.create(CaptureEffect.Kind.ANVIL, sky, ground, Color.WHITE, cell * 1.3)
	_run(host, anvil, 1.6)
	await host.get_tree().create_timer(0.56).timeout
	# CLANG: flat as a pancake.
	AudioManager.play_capture_impact("Anvil")
	victim.face = PawnToken.Face.NORMAL
	victim.knocked_out = true
	victim.squash = Vector2(1.75, 0.26)
	_effect(host, CaptureEffect.Kind.SHOCKWAVE, ground, ground, Color("ffcf70"), cell * 0.9, "", 0.45)
	_effect(host, CaptureEffect.Kind.DUST, ground, ground, Color("e8d8b8"), cell * 0.8, "", 0.6)
	_effect(host, CaptureEffect.Kind.BURST, ground + Vector2(0, -cell * 0.3), ground + Vector2(0, -cell * 0.3), Color("ffe066"), cell * 0.35, "", 0.3)
	_shake(host, 0.022, 0.26)
	tween = host.create_tween()
	tween.tween_property(attacker, "arm_raise", 0.0, 0.25)
	await host.get_tree().create_timer(0.75).timeout
	# Boing! Back up like a spring.
	AudioManager.play_capture_boing()
	victim.knocked_out = false
	victim.dizzy = true
	tween = host.create_tween()
	tween.tween_property(victim, "squash", Vector2(0.72, 1.4), 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(victim, "lift", cell * 0.35, 0.14)
	tween.tween_property(victim, "squash", Vector2.ONE, 0.4).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(victim, "lift", 0.0, 0.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	await tween.finished
	# A dizzy wobble all the way home.
	var start := victim.position
	var wobble := func(t: float) -> void:
		victim.position = start.lerp(home, t) + Vector2(sin(t * TAU * 2.0) * cell * 0.15 * (1.0 - t), -absf(sin(t * PI * 4.0)) * cell * 0.18)
		victim.rotation = sin(t * TAU * 3.0) * 0.32 * (1.0 - t * 0.6)
	tween = host.create_tween()
	tween.tween_method(wobble, 0.0, 1.0, 0.95)
	await tween.finished
	victim.position = home
	victim.rotation = 0.0


## After a funny capture the opponent is already home: tidy up both pawns.
static func _funny_finish(host: Control, attacker: PawnToken, victim: PawnToken, centre: Vector2, home: Vector2, normal_radius: float) -> void:
	var tween := host.create_tween().set_parallel()
	tween.tween_property(attacker, "prop_scale", 0.0, 0.25)
	tween.tween_property(attacker, "arm_raise", 0.0, 0.25)
	tween.tween_property(attacker, "lean", 0.0, 0.25)
	tween.tween_property(attacker, "position", centre, 0.32).set_trans(Tween.TRANS_SINE)
	tween.tween_property(attacker, "radius", normal_radius, 0.32).set_trans(Tween.TRANS_SINE)
	tween.tween_property(victim, "radius", normal_radius, 0.32).set_trans(Tween.TRANS_SINE)
	await tween.finished
	victim.position = home
	victim.rotation = 0.0
	victim.scale = Vector2.ONE
	victim.modulate = Color(1, 1, 1, 1)
	victim.visible = true
	victim.dizzy = false
	victim.knocked_out = false
	victim.lift = 0.0
	victim.z_index = 0
	attacker.z_index = 0
	host.rotation = 0.0
	host.z_index = 0
	reset_pose(victim)
	reset_pose(attacker)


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
	pawn.prop_charge = 0.0
	pawn.arm_aim = 0.0
	pawn.costume = PawnToken.Costume.NONE
	pawn.arm_raise = 0.0
	pawn.kick = 0.0
	pawn.lift = 0.0
	pawn.squash = Vector2.ONE
	pawn.lean = 0.0
	pawn.face = PawnToken.Face.NORMAL


static func _effect(host: Node, kind: int, from: Vector2, to: Vector2, color: Color, size_px: float, text: String, duration: float) -> void:
	await _run(host, CaptureEffect.create(kind, from, to, color, size_px, text), duration)


## Adds an effect to the board, runs it, and frees it when done.
static func _run(host: Node, effect: CaptureEffect, duration: float) -> void:
	host.add_child(effect)
	var tween := host.create_tween()
	tween.tween_property(effect, "progress", 1.0, duration)
	tween.tween_callback(effect.queue_free)
	await tween.finished
