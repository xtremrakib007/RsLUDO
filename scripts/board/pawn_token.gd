class_name PawnToken
extends Node2D
## A pawn drawn as a small cartoon person: shoes, legs with knees, trousers,
## shaded shirt with belt and collar, arms with elbows, a face with eyebrows,
## blinking eyes and a smile, and a hairstyle per colour.
## Poses for animation: a proper walk cycle (knees, arm swing, bob, lean),
## a raised arm holding a prop (only during a capture), squash, facing,
## dizzy stars, a knocked-out face, and a gentle idle bounce.
## Animations (board moves, CaptureAnimator) only set these properties.

enum Prop { NONE, SNIPER, SWORD, HAMMER, WAND, FEATHER }
## Cartoon faces for the funny captures. NORMAL is the everyday face.
enum Face { NORMAL, INHALE, SNEEZE, LAUGH, WORRIED }
## Put on during two of the captures: a suit of armour, or a flying hero's cape.
enum Costume { NONE, ARMOR, CAPE }

var seat: int = 0:
	set(value):
		seat = value
		queue_redraw()
## The token the player wears (Rewards.TOKENS id), with "_m" or "_f" after it when the
## player chose a male or female avatar. Unknown ids look like Classic.
var look: String = "classic":
	set(value):
		look = value
		_avatar = look.right(1) if look.ends_with("_m") or look.ends_with("_f") else ""
		_wears = look.trim_suffix("_" + _avatar) if not _avatar.is_empty() else look
		queue_redraw()
var _wears: String = "classic"
## "m", "f", or empty: hair then goes by the seat, some of each.
var _avatar: String = ""
## Roughly half a board square. The figure is about 2 x radius tall.
var radius: float = 20.0:
	set(value):
		radius = maxf(value, 1.0)
		queue_redraw()
## Glowing ring showing this pawn can be moved.
var highlighted: bool = false:
	set(value):
		highlighted = value
		if not value:
			lift = 0.0
		queue_redraw()
## Height above the ground while hopping or flying, in pixels.
var lift: float = 0.0
## 1 faces right, -1 faces left.
var facing: float = 1.0
## 0 = arm down, 1 = front arm raised forward (holding the prop).
var arm_raise: float = 0.0
## What the front hand holds. Only capture animations set this; walking never does.
var prop: int = Prop.NONE
var prop_scale: float = 1.0
## Extra rotation of the held prop (for swings), radians.
var prop_angle: float = 0.0
## The hammer crackles with lightning: 0 = not at all, 1 = fully charged.
var prop_charge: float = 0.0
## Turns the raised arm away from its usual angle, radians (negative is up).
var arm_aim: float = 0.0
## What the pawn has put on for a capture (Costume).
var costume: int = Costume.NONE:
	set(value):
		costume = value
		queue_redraw()
## 0 = standing, 1 = front leg kicked straight out (kick-out capture).
var kick: float = 0.0
## Body squash from the feet (hit reactions, landing).
var squash: Vector2 = Vector2.ONE
var dizzy: bool = false
## Expression for the funny captures (Face). Only capture animations set this.
var face: int = Face.NORMAL:
	set(value):
		face = value
		queue_redraw()
## Leaning the whole body: positive is forward (the way the pawn faces), radians.
var lean: float = 0.0
## Knocked out: X eyes, no stars (used while flying back to base).
var knocked_out: bool = false
## Progress through the current walking step (0..1); 0 when standing.
var walk_t: float = 0.0
## Counts steps so the legs alternate.
var step_index: int = 0
## Ladder climbing: arms reach up alternately while > 0.
var climb_t: float = 0.0
var _time: float = 0.0
## Ready-made pictures of standing pawns, shared by the whole board (optional).
var pictures: PawnPictures
## This pawn is only drawn into those pictures: no shadow, and the feet at its position.
var model := false
var _still: Node2D
## What the picture was last drawn with: [texture, region, radius].
var _still_shows := []
static var _plain: CanvasItemMaterial
## Flight path used by set_fly() (knockback after a capture).
var fly_start: Vector2 = Vector2.ZERO
var fly_end: Vector2 = Vector2.ZERO
var fly_height: float = 0.0

const HAIR_COLORS := [Color("5a2e1a"), Color("1d1d26"), Color("c47a2c"), Color("2b1a12"), Color("3a2016"), Color("7a3b1e")]
const PANTS_COLOR := Color("34405e")
const SHOE_COLOR := Color("2a2230")
const ARMOR_LIGHT := Color("c3cddd")
const ARMOR_GLOW := Color("6ff3ff")


func _ready() -> void:
	_time = seat * 0.7


func _process(delta: float) -> void:
	_time += delta
	if highlighted:
		lift = absf(sin(_time * 4.5)) * radius * 0.3
		queue_redraw()
	elif _walking() or absf(lift) > 0.01 or costume != Costume.NONE or arm_raise > 0.01 or kick > 0.01 or prop != Prop.NONE or dizzy or knocked_out or climb_t > 0.0 or face != Face.NORMAL or absf(lean) > 0.001 or squash.distance_to(Vector2.ONE) > 0.01:
		# Static pawns do not redraw every frame. Only animated poses need a fresh draw.
		queue_redraw()


## Hop curve for one step: t goes 0 -> 1 over the step.
func set_hop(t: float) -> void:
	var clamped := clampf(t, 0.0, 1.0)
	lift = sin(clamped * PI) * radius * 0.24
	walk_t = clamped if clamped < 1.0 else 0.0
	# A little squash as the foot lands.
	var landing := clampf((clamped - 0.85) / 0.15, 0.0, 1.0)
	squash = Vector2(1.0 + 0.12 * sin(landing * PI), 1.0 - 0.12 * sin(landing * PI))


## Called once before each step so legs alternate.
func next_step(direction_x: float) -> void:
	step_index += 1
	if absf(direction_x) > 0.5:
		facing = signf(direction_x)


## Position along a high, spinning arc from fly_start to fly_end (t = 0..1).
func set_fly(t: float) -> void:
	position = fly_start.lerp(fly_end, t) + Vector2(0, -sin(t * PI) * fly_height)
	rotation = t * TAU * 2.0


func set_climb(t: float) -> void:
	climb_t = t


## Where the front hand is, in the parent's coordinates.
func hand_position() -> Vector2:
	return position + _body_transform() * _hand_local()


## Tip of the held prop (the rifle's muzzle), in the parent's coordinates.
func muzzle_position() -> Vector2:
	var along := Vector2.from_angle(_front_arm_angle() + prop_angle) * radius * 1.46 * prop_scale
	return position + _body_transform() * (_hand_local() + along)


## Centre of the head, in the parent's coordinates.
func head_position() -> Vector2:
	return position + _body_transform() * Vector2(0, -radius * 1.62)


## The mouth, in the parent's coordinates.
func mouth_position() -> Vector2:
	return position + _body_transform() * Vector2(radius * 0.13, -radius * 1.42)


## The kicking foot, in the parent's coordinates.
func kick_foot_position() -> Vector2:
	var r := radius
	var hip := Vector2(r * 0.12, -r * 0.62)
	return position + _body_transform() * (hip + Vector2.from_angle(PI * 0.5 - 1.45 * kick) * r * 0.62)


## Standing normally, as in the pictures. Hopping, facing and leaning only move the picture.
func is_resting() -> bool:
	return not (_walking() or arm_raise > 0.01 or kick > 0.01 or prop != Prop.NONE or costume != Costume.NONE or dizzy or knocked_out or climb_t > 0.0 or face != Face.NORMAL)


func _blinking() -> bool:
	# The extra second: a pawn that is drawn only once must not be caught with its eyes shut.
	return not model and fmod(_time + seat * 1.3 + 1.0, 3.7) < 0.12


## Shows the ready-made picture instead of drawing the figure, if there is one.
func _show_picture(body: Transform2D) -> bool:
	var usable := pictures != null and pictures.has(seat, look) and is_resting() and not (highlighted and _blinking())
	if _still != null:
		_still.visible = usable
	if not usable:
		return false
	if _still == null:
		_still = Node2D.new()
		if _plain == null:
			# Colours in a see-through texture are already multiplied by their alpha.
			_plain = CanvasItemMaterial.new()
			_plain.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
		_still.material = _plain
		_still.draw.connect(_draw_still)
		add_child(_still)
	_still.transform = body
	var wanted := [pictures.texture(), pictures.region(seat), radius]
	if _still_shows != wanted:
		_still_shows = wanted
		_still.queue_redraw()
	return true


func _draw_still() -> void:
	if pictures != null and pictures.has(seat, look):
		_still.draw_texture_rect_region(pictures.texture(), Rect2(PawnPictures.ROOM.position * radius, PawnPictures.ROOM.size * radius), pictures.region(seat))


func _walking() -> bool:
	return walk_t > 0.0 and walk_t < 1.0


func _stride() -> float:
	return 1.0 if step_index % 2 == 0 else -1.0


func _body_transform() -> Transform2D:
	var r := radius
	var bob := 0.0
	if _walking():
		bob = -absf(sin(walk_t * TAU)) * r * 0.06
	var tilt := 0.16 * facing if _walking() else 0.0
	tilt += lean * facing
	return Transform2D(tilt, Vector2(facing * squash.x, squash.y), 0.0, Vector2(0, r * 0.95 - lift + bob))


# Joint positions (feet at y = 0, figure about 2r tall, facing +x).
func _shoulder(front: bool) -> Vector2:
	return Vector2(radius * (0.3 if front else -0.22), -radius * 1.12)


func _front_arm_angle() -> float:
	if climb_t > 0.0:
		return -PI * 0.5 + sin(climb_t * TAU * 3.0) * 0.5
	var swing := -cos(walk_t * PI) * 0.55 * _stride() if _walking() else 0.0
	var down := PI * 0.5 + swing
	return lerpf(down, -PI * 0.15 + arm_aim, clampf(arm_raise, 0.0, 1.0))


func _back_arm_angle() -> float:
	if climb_t > 0.0:
		return -PI * 0.5 - sin(climb_t * TAU * 3.0) * 0.5
	var swing := cos(walk_t * PI) * 0.55 * _stride() if _walking() else 0.0
	return PI * 0.5 + swing


func _hand_local() -> Vector2:
	var angle := _front_arm_angle()
	var elbow := _shoulder(true) + Vector2.from_angle(angle) * radius * 0.32
	return elbow + Vector2.from_angle(angle - 0.25 * (1.0 - arm_raise)) * radius * 0.3


func _draw() -> void:
	var r := radius
	var shirt := Palette.seat_color(seat)
	var shirt_dark := shirt.darkened(0.25)
	var shirt_light := shirt.lightened(0.25)
	var outline := shirt.darkened(0.55)
	var skin := Palette.skin_tone(seat)
	var skin_dark := skin.darkened(0.18)
	var line_width := maxf(1.2, r * 0.06)
	var armored := costume == Costume.ARMOR
	if armored:
		skin = ARMOR_LIGHT
		skin_dark = ARMOR_LIGHT.darkened(0.25)

	if highlighted:
		var pulse := 0.5 + 0.5 * sin(_time * 6.0)
		var ring := r * (1.05 + 0.15 * pulse)
		draw_circle(Vector2(0, r * 0.25), ring, Color(Palette.ACCENT, 0.4))
		draw_arc(Vector2(0, r * 0.25), ring, 0.0, TAU, 40, Palette.ACCENT, maxf(3.0, r * 0.18), true)
		draw_arc(Vector2(0, r * 0.25), ring + r * 0.12, 0.0, TAU, 40, Color(1, 1, 1, 0.8), maxf(1.5, r * 0.06), true)

	# Ground shadow, smaller while in the air. A pawn tumbling or upside down
	# (rolling, flying, landing head-first) casts none, since it would turn with it.
	if not model and absf(wrapf(rotation, -PI, PI)) < 0.6:
		var shadow_scale := 1.0 - clampf(lift / (r * 2.0), 0.0, 0.6)
		draw_set_transform(Vector2(0, r * 0.95), 0.0, Vector2(shadow_scale, 0.3 * shadow_scale))
		draw_circle(Vector2.ZERO, r * 0.6, Color(0, 0, 0, 0.3))

	var body_xf := Transform2D.IDENTITY if model else _body_transform()
	if _show_picture(body_xf):
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		return
	draw_set_transform_matrix(body_xf)
	if costume == Costume.CAPE or (_wears == "hero" and not armored):
		_draw_cape(r)
	if armored and lift > r * 0.1:
		_draw_jets(r)

	# Back arm, back leg, then front leg (so the front leg overlaps).
	_draw_arm(_shoulder(false), _back_arm_angle(), shirt_dark, skin_dark, false)
	_draw_leg(-1.0, r)
	_draw_leg(1.0, r)

	# Torso: shaded shirt, collar and belt.
	var torso := PackedVector2Array([
		Vector2(-r * 0.32, -r * 0.6), Vector2(-r * 0.36, -r * 1.05), Vector2(-r * 0.22, -r * 1.2),
		Vector2(r * 0.22, -r * 1.2), Vector2(r * 0.38, -r * 1.05), Vector2(r * 0.34, -r * 0.6),
	])
	var dress := _avatar == "f" and not armored
	if dress:
		# A narrow waist and a tunic that widens below the belt.
		torso = PackedVector2Array([
			Vector2(-r * 0.46, -r * 0.36), Vector2(-r * 0.25, -r * 0.66), Vector2(-r * 0.34, -r * 1.05), Vector2(-r * 0.2, -r * 1.2),
			Vector2(r * 0.2, -r * 1.2), Vector2(r * 0.36, -r * 1.05), Vector2(r * 0.27, -r * 0.66), Vector2(r * 0.48, -r * 0.36),
		])
	draw_colored_polygon(torso, shirt)
	var shade := PackedVector2Array([Vector2(-r * 0.32, -r * 0.6), Vector2(-r * 0.36, -r * 1.05), Vector2(-r * 0.22, -r * 1.2), Vector2(-r * 0.12, -r * 1.2), Vector2(-r * 0.16, -r * 0.6)])
	if dress:
		shade = PackedVector2Array([Vector2(-r * 0.46, -r * 0.36), Vector2(-r * 0.25, -r * 0.66), Vector2(-r * 0.34, -r * 1.05), Vector2(-r * 0.2, -r * 1.2), Vector2(-r * 0.12, -r * 1.2), Vector2(-r * 0.12, -r * 0.66), Vector2(-r * 0.24, -r * 0.36)])
	draw_colored_polygon(shade, shirt_dark)
	draw_line(Vector2(r * 0.18, -r * 1.05), Vector2(r * 0.2, -r * 0.7), shirt_light, r * 0.07, true)
	if dress:
		draw_rect(Rect2(Vector2(-r * 0.27, -r * 0.7), Vector2(r * 0.55, r * 0.09)), shirt_light)
	else:
		draw_rect(Rect2(Vector2(-r * 0.33, -r * 0.68), Vector2(r * 0.67, r * 0.1)), Color("3a2a1e"))
	draw_rect(Rect2(Vector2(-r * 0.05, -r * 0.69), Vector2(r * 0.1, r * 0.12)), Color("e2b23a"))
	var torso_outline := torso.duplicate()
	torso_outline.append(torso[0])
	draw_polyline(torso_outline, outline, line_width, true)
	draw_colored_polygon(PackedVector2Array([Vector2(-r * 0.14, -r * 1.2), Vector2(0, -r * 1.06), Vector2(r * 0.14, -r * 1.2)]), shirt_light)
	if armored:
		_draw_chest_plate(r, line_width)
	elif costume == Costume.CAPE:
		_draw_star(Vector2(r * 0.03, -r * 0.92), r * 0.17, Color("ffdc5a"))

	# Neck and head.
	draw_rect(Rect2(Vector2(-r * 0.08, -r * 1.3), Vector2(r * 0.16, r * 0.14)), skin_dark)
	var head_at := Vector2(0, -r * 1.62)
	match "armor" if armored else _wears:
		"armor":
			_draw_helmet(head_at, r * 0.4, line_width)
		"robot":
			_draw_robot_head(head_at, r * 0.4, line_width)
		"panda":
			_draw_panda_head(head_at, r * 0.4, line_width)
		_:
			_draw_head(head_at, r * 0.4, skin, skin_dark, outline, line_width)
			_draw_headwear(head_at, r * 0.4, skin, line_width)

	# Front arm, with the prop in its hand during a capture.
	_draw_arm(_shoulder(true), _front_arm_angle(), shirt, skin, true)
	if prop != Prop.NONE and prop_scale > 0.01:
		var prop_xf := body_xf * Transform2D(_front_arm_angle() + prop_angle, Vector2(prop_scale, prop_scale), 0.0, _hand_local())
		draw_set_transform_matrix(prop_xf)
		_draw_prop(r)
		draw_set_transform_matrix(body_xf)

	if dizzy:
		var head := Vector2(0, -r * 1.62)
		for i in 3:
			var a := _time * 5.0 + i * TAU / 3.0
			var p := head + Vector2(cos(a) * r * 0.5, -r * 0.5 + sin(a) * r * 0.14)
			_draw_star(p, r * 0.13, Palette.ACCENT)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# --- Tokens (Rewards.TOKENS) ------------------------------------------------

## What the King, Ninja, Wizard, Hero and Astronaut wear over the everyday head.
func _draw_headwear(c: Vector2, h: float, skin: Color, line_width: float) -> void:
	var team := Palette.seat_color(seat)
	match _wears:
		"king":
			var gold := Color("ffcf3f")
			var crown := PackedVector2Array([
				c + Vector2(-h * 0.95, -h * 0.45), c + Vector2(-h * 1.1, -h * 1.5), c + Vector2(-h * 0.5, -h * 1.05),
				c + Vector2(0, -h * 1.75), c + Vector2(h * 0.5, -h * 1.05), c + Vector2(h * 1.1, -h * 1.5), c + Vector2(h * 0.95, -h * 0.45)])
			draw_colored_polygon(crown, gold)
			crown.append(crown[0])
			draw_polyline(crown, Color("9a5f0a"), line_width, true)
			for tip in [Vector2(-1.1, -1.5), Vector2(0, -1.75), Vector2(1.1, -1.5)]:
				draw_circle(c + tip * h, h * 0.15, Color("fff3c4"))
			draw_circle(c + Vector2(0, -h * 0.8), h * 0.17, team.lightened(0.15))
			draw_circle(c + Vector2(-h * 0.55, -h * 0.72), h * 0.1, Color("e0435a"))
			draw_circle(c + Vector2(h * 0.55, -h * 0.72), h * 0.1, Color("2e86de"))
		"ninja":
			var cloth := Color("23263a")
			if _avatar == "f":
				# A long ponytail out of the back of the hood.
				var hair: Color = HAIR_COLORS[seat % HAIR_COLORS.size()]
				draw_polyline(PackedVector2Array([c + Vector2(-h * 0.8, -h * 0.5), c + Vector2(-h * 1.5, -h * 0.1), c + Vector2(-h * 1.55, h * 0.9), c + Vector2(-h * 1.3, h * 1.5)]), hair, h * 0.4, true)
			# Hood, with a slit left open for the eyes.
			draw_circle(c, h * 1.12, cloth)
			draw_colored_polygon(_ellipse(c + Vector2(h * 0.28, h * 0.02), h * 0.76, h * 0.3), skin)
			_draw_token_eyes(c + Vector2(h * 0.05, h * 0.03), c + Vector2(h * 0.55, h * 0.03), h, Palette.TEXT_DARK, line_width, true)
			# Headband in the seat's colour, its tails flying behind.
			draw_arc(c, h * 1.02, PI * 1.1, PI * 1.9, 16, team, h * 0.3, true)
			var knot := c + Vector2(-h * 1.0, -h * 0.35)
			for tail in [Vector2(-0.85, -0.25), Vector2(-0.8, 0.35)]:
				draw_line(knot, knot + tail * h, team.darkened(0.15), h * 0.2, true)
		"wizard":
			var cloth := Color("5a3fc0")
			var hat := PackedVector2Array([c + Vector2(-h * 0.95, -h * 0.55), c + Vector2(-h * 0.35, -h * 1.5), c + Vector2(-h * 0.5, -h * 2.3), c + Vector2(h * 0.35, -h * 1.6), c + Vector2(h * 0.95, -h * 0.55)])
			draw_colored_polygon(hat, cloth)
			draw_polyline(hat, cloth.darkened(0.4), line_width, true)
			draw_line(c + Vector2(-h * 0.88, -h * 0.72), c + Vector2(h * 0.88, -h * 0.72), team, h * 0.26, true)
			draw_colored_polygon(_ellipse(c + Vector2(0, -h * 0.52), h * 1.45, h * 0.24), cloth.darkened(0.15))
			_draw_star(c + Vector2(h * 0.05, -h * 1.28), h * 0.26, Color("ffdc5a"))
			# A short white beard.
			if _avatar != "f":
				draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.35, h * 0.62), c + Vector2(h * 0.85, h * 0.55), c + Vector2(h * 0.35, h * 1.45)]), Color("f2f4fb"))
		"hero":
			# Eye mask in a dark shade of the seat's colour.
			var mask := team.darkened(0.45)
			draw_colored_polygon(_ellipse(c + Vector2(h * 0.26, h * 0.03), h * 0.78, h * 0.32), mask)
			draw_line(c + Vector2(-h * 0.95, -h * 0.05), c + Vector2(-h * 0.3, 0), mask, h * 0.2, true)
			_draw_token_eyes(c + Vector2(h * 0.02, h * 0.03), c + Vector2(h * 0.52, h * 0.03), h, Palette.TEXT_DARK, line_width, true)
		"astronaut":
			var white := Color("f1f4fb")
			draw_circle(c, h * 1.4, Color(0.62, 0.86, 1.0, 0.24))
			draw_arc(c, h * 1.4, 0.0, TAU, 40, white, h * 0.24, true)
			draw_arc(c, h * 1.53, 0.0, TAU, 40, Color("7d88a6"), line_width, true)
			draw_arc(c, h * 1.1, PI * 1.55, PI * 1.85, 10, Color(1, 1, 1, 0.75), h * 0.12, true)
			draw_line(c + Vector2(-h * 0.8, h * 1.36), c + Vector2(h * 0.8, h * 1.36), team, h * 0.24, true)
			draw_line(c + Vector2(-h * 0.7, -h * 1.3), c + Vector2(-h * 0.95, -h * 1.85), Color("7d88a6"), line_width * 1.3, true)
			draw_circle(c + Vector2(-h * 0.95, -h * 1.9), h * 0.16, Color("ff5a5a"))


## The Hero's cape, behind the body. It streams out behind while walking.
func _draw_cape(r: float) -> void:
	var team := Palette.seat_color(seat)
	var flow := r * (0.55 if _walking() else 0.18)
	if costume == Costume.CAPE:
		flow = r * (0.3 + 0.12 * sin(_time * 22.0))
	var cape := PackedVector2Array([Vector2(-r * 0.2, -r * 1.2), Vector2(r * 0.2, -r * 1.2), Vector2(r * 0.42, -r * 0.3), Vector2(-r * 0.6 - flow, -r * 0.12), Vector2(-r * 0.45, -r * 0.8)])
	draw_colored_polygon(cape, team.lerp(Color("ffcf3f"), 0.75))
	cape.append(cape[0])
	draw_polyline(cape, team.darkened(0.5), maxf(1.0, r * 0.05), true)


func _draw_robot_head(c: Vector2, h: float, line_width: float) -> void:
	var metal := Color("b9c4d8")
	var team := Palette.seat_color(seat)
	if _avatar == "f":
		_draw_bow(c + Vector2(-h * 0.7, -h * 1.05), h)
	draw_line(c + Vector2(0, -h * 0.9), c + Vector2(0, -h * 1.5), Color("6d7890"), h * 0.14, true)
	draw_circle(c + Vector2(0, -h * 1.6), h * 0.22, team.lightened(0.15))
	for side in [-1.0, 1.0]:
		draw_rect(Rect2(c + Vector2(side * h * 1.08 - h * 0.14, -h * 0.25), Vector2(h * 0.28, h * 0.6)), Color("6d7890"))
	var box := Rect2(c + Vector2(-h, -h * 0.95), Vector2(h * 2.0, h * 1.85))
	draw_style_box(UIKit.flat_style(metal, maxi(1, int(h * 0.32)), Color("56617a"), maxi(1, int(line_width))), box)
	draw_line(c + Vector2(-h * 0.7, -h * 0.7), c + Vector2(h * 0.7, -h * 0.7), team, h * 0.18, true)
	draw_style_box(UIKit.flat_style(Color("1b2340"), maxi(1, int(h * 0.2)), Color.TRANSPARENT, 0), Rect2(c + Vector2(-h * 0.62, -h * 0.42), Vector2(h * 1.46, h * 0.62)))
	_draw_token_eyes(c + Vector2(-h * 0.18, -h * 0.1), c + Vector2(h * 0.48, -h * 0.1), h, Color("5ff0ff"), line_width, false)
	for i in 4:
		draw_line(c + Vector2(-h * 0.3 + i * h * 0.28, h * 0.42), c + Vector2(-h * 0.3 + i * h * 0.28, h * 0.68), Color("56617a"), line_width, true)


func _draw_panda_head(c: Vector2, h: float, line_width: float) -> void:
	var black := Color("23242e")
	draw_circle(c + Vector2(-h * 0.75, -h * 0.85), h * 0.42, black)
	draw_circle(c + Vector2(h * 0.75, -h * 0.85), h * 0.42, black)
	draw_circle(c, h * 1.1, Color("f7f7fb"))
	draw_arc(c, h * 1.1, 0.0, TAU, 32, Color("8b8fa3"), line_width, true)
	if _avatar == "f":
		_draw_bow(c + Vector2(-h * 0.45, -h * 1.0), h)
	# Dark eye patches, a nose and a smile, looking the way the pawn faces.
	draw_colored_polygon(_ellipse(c + Vector2(-h * 0.18, h * 0.02), h * 0.27, h * 0.33), black)
	draw_colored_polygon(_ellipse(c + Vector2(h * 0.58, h * 0.02), h * 0.27, h * 0.33), black)
	_draw_token_eyes(c + Vector2(-h * 0.14, 0), c + Vector2(h * 0.54, 0), h, Palette.TEXT_DARK, line_width, true)
	draw_colored_polygon(_ellipse(c + Vector2(h * 0.24, h * 0.36), h * 0.16, h * 0.11), black)
	draw_arc(c + Vector2(h * 0.24, h * 0.5), h * 0.2, 0.25, PI - 0.25, 8, black, line_width, true)


## Eyes for tokens with their own face: open, blinking, laughing or knocked out.
func _draw_token_eyes(a: Vector2, b: Vector2, h: float, color: Color, line_width: float, whites: bool) -> void:
	var pen := maxf(line_width, h * 0.1)
	for e in [a, b]:
		if knocked_out or dizzy:
			var x_color := Color.WHITE if _wears == "panda" else color
			draw_line(e + Vector2(-1, -1) * h * 0.13, e + Vector2(1, 1) * h * 0.13, x_color, pen, true)
			draw_line(e + Vector2(-1, 1) * h * 0.13, e + Vector2(1, -1) * h * 0.13, x_color, pen, true)
		elif face in [Face.LAUGH, Face.SNEEZE, Face.INHALE]:
			draw_arc(e + Vector2(0, h * 0.06), h * 0.14, PI * 1.1, PI * 1.9, 8, Color.WHITE if _wears == "panda" else color, pen, true)
		elif whites:
			draw_circle(e, h * 0.17, Color.WHITE)
			draw_circle(e + Vector2(h * 0.05, -h * 0.08 if face == Face.WORRIED else h * 0.02), h * 0.1, color)
		else:
			draw_circle(e, h * (0.21 if face == Face.WORRIED else 0.16), color)
		if _avatar == "f" and not (knocked_out or dizzy):
			_draw_lashes(e, h, Color.WHITE if _wears == "panda" else color, pen * 0.7)


func _draw_leg(side: float, r: float) -> void:
	# side -1 = back leg, 1 = front leg. During a step one leg swings forward and bends.
	var hip := Vector2(side * r * 0.12, -r * 0.62)
	var swing := 0.0
	var bend := 0.0
	if _walking():
		var forward := side * _stride()
		swing = -cos(walk_t * PI) * 0.58 * forward
		bend = sin(walk_t * PI) * 0.8 if forward > 0.0 else 0.0
	var thigh_dir := Vector2.from_angle(PI * 0.5 - swing)
	var knee := hip + thigh_dir * r * 0.32
	var shin_dir := Vector2.from_angle(PI * 0.5 - swing + bend)
	var foot := knee + shin_dir * r * 0.3
	if side > 0.0 and kick > 0.0:
		# Kick: the front leg swings up and out, straightening at full extension.
		swing = lerpf(swing, 1.45, kick)
		bend = lerpf(bend, 0.0, kick)
		thigh_dir = Vector2.from_angle(PI * 0.5 - swing)
		knee = hip + thigh_dir * r * 0.32
		shin_dir = Vector2.from_angle(PI * 0.5 - swing + bend)
		foot = knee + shin_dir * r * 0.3
	elif side < 0.0 and kick > 0.0:
		# Lean back on the standing leg.
		foot += Vector2(-r * 0.08 * kick, 0.0)
	var cloth := Palette.seat_color(seat).darkened(0.3) if costume == Costume.ARMOR else PANTS_COLOR
	var pants := cloth if side > 0 else cloth.darkened(0.2)
	draw_line(hip, knee, pants, r * 0.2, true)
	draw_line(knee, foot, pants, r * 0.18, true)
	draw_circle(knee, r * 0.09, pants)
	var shoe := PackedVector2Array([foot + Vector2(-r * 0.09, -r * 0.06), foot + Vector2(r * 0.2, -r * 0.05), foot + Vector2(r * 0.22, r * 0.04), foot + Vector2(-r * 0.1, r * 0.04)])
	var leather := ARMOR_LIGHT.darkened(0.15) if costume == Costume.ARMOR else SHOE_COLOR
	draw_colored_polygon(shoe, leather if side > 0 else leather.lightened(0.1))


func _draw_arm(shoulder: Vector2, angle: float, sleeve: Color, skin: Color, front: bool) -> void:
	var r := radius
	var elbow := shoulder + Vector2.from_angle(angle) * r * 0.32
	var forearm_angle := angle - (0.25 * (1.0 - arm_raise) if front else -0.25)
	var hand := elbow + Vector2.from_angle(forearm_angle) * r * 0.3
	draw_line(shoulder, elbow, sleeve, r * 0.17, true)
	draw_circle(shoulder, r * 0.1, sleeve)
	draw_line(elbow, hand, skin, r * 0.13, true)
	draw_circle(hand, r * 0.09, skin)


func _draw_head(centre: Vector2, head_r: float, skin: Color, skin_dark: Color, outline: Color, line_width: float) -> void:
	var hair: Color = HAIR_COLORS[seat % HAIR_COLORS.size()]
	# Back hair (ponytail / long hair) behind the head.
	if _avatar == "f":
		_draw_long_hair(centre, head_r, hair)
	elif _avatar == "m":
		pass
	elif seat == 1:
		draw_circle(centre + Vector2(-head_r * 1.0, head_r * 0.1), head_r * 0.38, hair)
	elif seat == 3:
		for i in 5:
			draw_circle(centre + Vector2(-head_r * 0.9 + i * head_r * 0.15, -head_r * 0.2 + (i % 2) * head_r * 0.2), head_r * 0.35, hair)
	# Ear, face with a shaded side.
	draw_circle(centre + Vector2(-head_r * 0.85, head_r * 0.1), head_r * 0.2, skin_dark)
	draw_circle(centre, head_r, skin)
	draw_arc(centre, head_r * 0.92, PI * 0.55, PI * 1.25, 16, skin_dark, head_r * 0.15, true)
	draw_arc(centre, head_r, 0.0, TAU, 32, skin_dark.darkened(0.3), line_width, true)
	# Hair styles per colour.
	var style := seat
	if _avatar == "f":
		style = 10 + seat
		draw_circle(centre + Vector2(-head_r * 0.85, head_r * 0.42), head_r * 0.1, Color("ffcf3f"))
	elif _avatar == "m" and seat in [1, 4, 5]:
		style = 20 + seat
	match style:
		10, 11, 12, 13, 14, 15:
			# A fringe swept to one side; the long hair is behind the head.
			draw_arc(centre, head_r * 0.92, PI * 0.98, PI * 1.98, 18, hair, head_r * 0.4, true)
			draw_colored_polygon(PackedVector2Array([centre + Vector2(-head_r * 0.95, -head_r * 0.6), centre + Vector2(head_r * 0.35, -head_r * 0.85), centre + Vector2(-head_r * 0.25, -head_r * 0.42), centre + Vector2(-head_r * 0.9, head_r * 0.1)]), hair)
			if style == 13:
				for i in 5:
					draw_circle(centre + Vector2(-head_r * 0.8 + i * head_r * 0.38, -head_r * 0.85 - (i % 2) * head_r * 0.12), head_r * 0.3, hair)
			elif style == 14:
				draw_circle(centre + Vector2(-head_r * 0.15, -head_r * 1.25), head_r * 0.38, hair)
				draw_arc(centre + Vector2(-head_r * 0.15, -head_r * 1.0), head_r * 0.24, PI, TAU, 8, Palette.seat_color(seat).lightened(0.25), head_r * 0.12, true)
		21:
			# Short hair with a side parting.
			draw_arc(centre, head_r * 0.92, PI * 0.97, PI * 1.97, 18, hair, head_r * 0.38, true)
			draw_colored_polygon(PackedVector2Array([centre + Vector2(-head_r * 0.5, -head_r * 0.95), centre + Vector2(head_r * 0.6, -head_r * 1.2), centre + Vector2(head_r * 0.98, -head_r * 0.45), centre + Vector2(head_r * 0.1, -head_r * 0.6)]), hair)
		24:
			# Short hair and a trimmed beard.
			draw_arc(centre, head_r * 0.9, PI * 1.0, PI * 1.97, 18, hair, head_r * 0.34, true)
			draw_arc(centre, head_r * 0.88, PI * 0.12, PI * 0.8, 16, hair, head_r * 0.26, true)
		25:
			# Hair combed up at the front.
			draw_arc(centre, head_r * 0.92, PI * 0.98, PI * 1.9, 18, hair, head_r * 0.36, true)
			draw_colored_polygon(PackedVector2Array([centre + Vector2(-head_r * 0.5, -head_r * 0.9), centre + Vector2(head_r * 0.2, -head_r * 1.5), centre + Vector2(head_r * 0.95, -head_r * 1.35), centre + Vector2(head_r * 0.8, -head_r * 0.6)]), hair)
		0:
			draw_arc(centre, head_r * 0.9, PI * 1.05, PI * 1.98, 16, hair, head_r * 0.4, true)
			for i in 4:
				var base := centre + Vector2(-head_r * 0.6 + i * head_r * 0.4, -head_r * 0.85)
				draw_colored_polygon(PackedVector2Array([base + Vector2(-head_r * 0.2, 0), base + Vector2(0, -head_r * 0.4), base + Vector2(head_r * 0.2, 0)]), hair)
		1:
			draw_arc(centre, head_r * 0.92, PI * 0.95, PI * 2.05, 18, hair, head_r * 0.42, true)
		2:
			# Cap in a contrasting colour.
			draw_arc(centre, head_r * 0.92, PI * 1.0, PI * 2.0, 18, Color("2f7fe0"), head_r * 0.5, true)
			draw_line(centre + Vector2(head_r * 0.2, -head_r * 0.55), centre + Vector2(head_r * 1.25, -head_r * 0.45), Color("2f7fe0"), head_r * 0.18, true)
			draw_arc(centre + Vector2(-head_r * 0.7, -head_r * 0.1), head_r * 0.25, PI * 0.5, PI * 1.5, 8, hair, head_r * 0.2, true)
		3:
			for i in 6:
				draw_circle(centre + Vector2(-head_r * 0.7 + i * head_r * 0.28, -head_r * 0.75 - (i % 2) * head_r * 0.1), head_r * 0.3, hair)
		4:
			# Short hair with a bun on top.
			draw_circle(centre + Vector2(-head_r * 0.15, -head_r * 1.2), head_r * 0.36, hair)
			draw_arc(centre, head_r * 0.9, PI * 1.0, PI * 2.0, 18, hair, head_r * 0.38, true)
		5:
			# Straight hair down the back of the head.
			draw_arc(centre, head_r * 0.94, PI * 0.72, PI * 1.95, 20, hair, head_r * 0.44, true)
	# Face, looking the way the pawn faces (+x).
	var eye_y := centre.y + head_r * 0.05
	if face != Face.NORMAL:
		_draw_funny_face(centre, head_r, eye_y, hair, skin_dark, line_width)
		return
	if knocked_out or dizzy:
		for ex in [head_r * 0.05, head_r * 0.5]:
			var e := Vector2(centre.x + ex, eye_y)
			draw_line(e + Vector2(-1, -1) * head_r * 0.12, e + Vector2(1, 1) * head_r * 0.12, Palette.TEXT_DARK, line_width, true)
			draw_line(e + Vector2(-1, 1) * head_r * 0.12, e + Vector2(1, -1) * head_r * 0.12, Palette.TEXT_DARK, line_width, true)
		draw_circle(centre + Vector2(head_r * 0.3, head_r * 0.5), head_r * 0.13, Color("7a2a2a"))
		return
	var blink := _blinking()
	for ex in [head_r * 0.05, head_r * 0.5]:
		var e := Vector2(centre.x + ex, eye_y)
		if blink:
			draw_line(e + Vector2(-head_r * 0.12, 0), e + Vector2(head_r * 0.12, 0), Palette.TEXT_DARK, line_width, true)
		else:
			draw_circle(e, head_r * 0.17, Color.WHITE)
			draw_circle(e + Vector2(head_r * 0.06, head_r * 0.02), head_r * 0.1, Palette.TEXT_DARK)
			draw_circle(e + Vector2(head_r * 0.1, -head_r * 0.04), head_r * 0.035, Color.WHITE)
		if _avatar == "f" and not blink:
			_draw_lashes(e, head_r, Palette.TEXT_DARK, line_width * 0.8)
		# Eyebrows: angry while attacking.
		var tilt := 0.12 if arm_raise > 0.5 else -0.04
		var brow := 0.36 if _avatar == "f" else 0.26
		draw_line(e + Vector2(-head_r * 0.14, -head_r * (brow + tilt)), e + Vector2(head_r * 0.14, -head_r * (brow - tilt)), hair, line_width * (0.7 if _avatar == "f" else 1.1), true)
	draw_circle(centre + Vector2(head_r * 0.42, head_r * 0.3), head_r * 0.08, skin_dark)
	if arm_raise > 0.5:
		draw_arc(centre + Vector2(head_r * 0.3, head_r * 0.52), head_r * 0.18, 0.1, PI - 0.1, 8, Palette.TEXT_DARK, line_width, true)
	else:
		draw_arc(centre + Vector2(head_r * 0.3, head_r * 0.45), head_r * 0.2, 0.3, PI - 0.3, 8, Color("d8365c") if _avatar == "f" else Color("8a3a3a"), line_width * (1.25 if _avatar == "f" else 1.0), true)
	draw_circle(centre + Vector2(head_r * 0.62, head_r * 0.35), head_r * 0.1, Color(1.0, 0.45, 0.45, 0.35))


## The cartoon faces used by the funny captures.
func _draw_funny_face(centre: Vector2, head_r: float, eye_y: float, hair: Color, skin_dark: Color, line_width: float) -> void:
	var dark := Palette.TEXT_DARK
	var mouth := centre + Vector2(head_r * 0.3, head_r * 0.48)
	match face:
		Face.INHALE:
			# About to sneeze: eyes half shut, eyebrows up, mouth open in an "ah".
			for ex in [head_r * 0.05, head_r * 0.5]:
				var e := Vector2(centre.x + ex, eye_y)
				draw_arc(e + Vector2(0, head_r * 0.08), head_r * 0.12, PI * 1.15, PI * 1.85, 8, dark, line_width * 0.8, true)
				draw_line(e + Vector2(-head_r * 0.14, -head_r * 0.38), e + Vector2(head_r * 0.14, -head_r * 0.44), hair, line_width * 1.1, true)
			draw_circle(mouth, head_r * 0.15, Color("5a1f24"))
			draw_circle(centre + Vector2(head_r * 0.52, head_r * 0.22), head_r * 0.11, Color(1.0, 0.4, 0.4, 0.55))
		Face.SNEEZE:
			# ACHOO: eyes squeezed shut, mouth wide open.
			for ex in [head_r * 0.05, head_r * 0.5]:
				var e := Vector2(centre.x + ex, eye_y)
				draw_polyline(PackedVector2Array([e + Vector2(-head_r * 0.13, -head_r * 0.09), e + Vector2(head_r * 0.08, 0), e + Vector2(-head_r * 0.13, head_r * 0.09)]), dark, line_width * 1.2, true)
			draw_colored_polygon(_ellipse(mouth + Vector2(0, head_r * 0.04), head_r * 0.2, head_r * 0.24), Color("5a1f24"))
			draw_circle(mouth + Vector2(0, head_r * 0.16), head_r * 0.09, Color("e86a7a"))
		Face.LAUGH:
			# Laughing hard: happy closed eyes, a big open grin and a tear of joy.
			for ex in [head_r * 0.05, head_r * 0.5]:
				var e := Vector2(centre.x + ex, eye_y)
				draw_arc(e + Vector2(0, head_r * 0.08), head_r * 0.12, PI * 1.1, PI * 1.9, 8, dark, line_width * 0.9, true)
			var grin := PackedVector2Array()
			for i in 13:
				var a := float(i) / 12.0 * PI
				grin.append(mouth + Vector2(cos(a) * head_r * 0.26, -head_r * 0.06 + sin(a) * head_r * 0.24))
			draw_colored_polygon(grin, Color("5a1f24"))
			draw_circle(mouth + Vector2(0, head_r * 0.11), head_r * 0.08, Color("e86a7a"))
			draw_circle(centre + Vector2(head_r * 0.62, head_r * 0.3), head_r * 0.13, Color(1.0, 0.4, 0.4, 0.5))
			draw_circle(centre + Vector2(head_r * 0.74, head_r * 0.1), head_r * 0.06, Color("8fd3ff"))
		Face.WORRIED:
			# Looking up at something falling: wide eyes, worried eyebrows, a small "o".
			for ex in [head_r * 0.05, head_r * 0.5]:
				var e := Vector2(centre.x + ex, eye_y)
				draw_circle(e, head_r * 0.2, Color.WHITE)
				draw_arc(e, head_r * 0.2, 0.0, TAU, 16, Color(dark, 0.5), line_width * 0.6, true)
				draw_circle(e + Vector2(head_r * 0.04, -head_r * 0.1), head_r * 0.07, dark)
				var inner := 1.0 if ex > head_r * 0.2 else -1.0
				draw_line(e + Vector2(-head_r * 0.14, -head_r * (0.34 + 0.06 * inner)), e + Vector2(head_r * 0.14, -head_r * (0.34 - 0.06 * inner)), hair, line_width * 1.1, true)
			draw_circle(mouth + Vector2(0, head_r * 0.04), head_r * 0.08, Color("5a1f24"))


## The hair behind the head of a female avatar, one style for each colour.
func _draw_long_hair(c: Vector2, h: float, hair: Color) -> void:
	if _wears == "astronaut":
		# Short enough for the helmet.
		draw_circle(c + Vector2(-h * 0.35, h * 0.2), h * 0.9, hair)
		return
	match seat:
		1:
			# A high ponytail.
			draw_polyline(PackedVector2Array([c + Vector2(-h * 0.7, -h * 0.7), c + Vector2(-h * 1.35, -h * 0.55), c + Vector2(-h * 1.5, h * 0.3), c + Vector2(-h * 1.3, h * 1.1)]), hair, h * 0.45, true)
			draw_circle(c + Vector2(-h * 1.3, h * 1.1), h * 0.2, hair)
		2:
			# Two plaits with ribbons.
			for side in [-1.0, 1.0]:
				for i in 4:
					draw_circle(c + Vector2(side * h * (0.95 + 0.06 * i), h * (0.1 + 0.36 * i)), h * (0.3 - 0.035 * i), hair)
				draw_circle(c + Vector2(side * h * 1.12, h * 1.4), h * 0.15, Palette.seat_color(seat).darkened(0.3))
		3:
			# Long curls.
			for i in 12:
				var side := -1.0 if i % 2 == 0 else 1.0
				draw_circle(c + Vector2(side * h * (0.85 + 0.12 * ((i / 2) % 2)), h * (-0.5 + 0.3 * (i / 2))), h * 0.36, hair)
		4:
			draw_circle(c + Vector2(-h * 0.3, h * 0.05), h * 0.95, hair)
		_:
			# Long and straight, or with a wave at the ends.
			var wave := 0.25 if seat == 0 else 0.0
			draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.7, -h * 0.9), c + Vector2(h * 0.7, -h * 0.9), c + Vector2(h * 1.12, h * 0.1), c + Vector2(h * (1.0 + wave), h * 1.25), c + Vector2(h * 0.5, h * 1.1), c + Vector2(-h * 0.5, h * 1.1), c + Vector2(-h * (1.1 + wave), h * 1.35), c + Vector2(-h * 1.18, h * 0.1)]), hair)


## Eyelashes at the outer corner of an eye.
func _draw_lashes(e: Vector2, h: float, color: Color, pen: float) -> void:
	pen = minf(pen, h * 0.07)
	draw_arc(e, h * 0.19, PI * 1.15, PI * 1.9, 8, color, pen, true)
	draw_line(e + Vector2(h * 0.15, -h * 0.1), e + Vector2(h * 0.29, -h * 0.19), color, pen, true)


## A pink ribbon bow, for the tokens without hair.
func _draw_bow(at: Vector2, h: float) -> void:
	var pink := Color("ff5f9e")
	for side in [-1.0, 1.0]:
		draw_colored_polygon(PackedVector2Array([at, at + Vector2(side * h * 0.5, -h * 0.32), at + Vector2(side * h * 0.5, h * 0.28)]), pink)
	draw_circle(at, h * 0.15, pink.darkened(0.2))


## The armour's front: a silver plate with a glowing six-sided light.
func _draw_chest_plate(r: float, line_width: float) -> void:
	draw_colored_polygon(PackedVector2Array([Vector2(-r * 0.24, -r * 1.13), Vector2(r * 0.3, -r * 1.13), Vector2(r * 0.24, -r * 0.78), Vector2(r * 0.03, -r * 0.7), Vector2(-r * 0.18, -r * 0.78)]), ARMOR_LIGHT)
	var at := Vector2(r * 0.05, -r * 0.95)
	var glow := 0.75 + 0.25 * sin(_time * 14.0)
	draw_circle(at, r * 0.21, Color(ARMOR_GLOW, 0.35 * glow))
	var light := PackedVector2Array()
	for i in 6:
		light.append(at + Vector2.from_angle(i * TAU / 6.0) * r * 0.12)
	draw_colored_polygon(light, ARMOR_GLOW.lerp(Color.WHITE, 0.4 * glow))
	light.append(light[0])
	draw_polyline(light, Color("3c4a63"), line_width * 0.7, true)


## The armour's helmet: the player's colour over a silver jaw, one long lit visor and a fin.
func _draw_helmet(c: Vector2, h: float, line_width: float) -> void:
	var team := Palette.seat_color(seat)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.75, -h * 0.75), c + Vector2(-h * 0.55, -h * 1.55), c + Vector2(h * 0.5, -h * 0.95)]), team.darkened(0.35))
	draw_circle(c, h * 1.08, team.darkened(0.12))
	draw_colored_polygon(PackedVector2Array([c + Vector2(-h * 0.35, h * 0.3), c + Vector2(h * 1.02, h * 0.3), c + Vector2(h * 0.75, h * 0.85), c + Vector2(h * 0.25, h * 1.1), c + Vector2(-h * 0.2, h * 0.95)]), ARMOR_LIGHT)
	draw_circle(c + Vector2(-h * 0.7, h * 0.1), h * 0.26, ARMOR_LIGHT.darkened(0.2))
	draw_arc(c, h * 1.08, 0.0, TAU, 32, team.darkened(0.6), line_width, true)
	draw_line(c + Vector2(-h * 0.3, h * 0.0), c + Vector2(h * 1.0, h * 0.0), Color("141a2c"), h * 0.42, true)
	draw_line(c + Vector2(-h * 0.18, h * 0.0), c + Vector2(h * 0.92, h * 0.0), ARMOR_GLOW, h * 0.2, true)
	draw_line(c + Vector2(h * 0.3, h * 0.6), c + Vector2(h * 0.7, h * 0.6), Color("56617a"), line_width, true)


## Flames under the armour's boots while it hovers.
func _draw_jets(r: float) -> void:
	for side: float in [-1.0, 1.0]:
		var at := Vector2(side * r * 0.12 + r * 0.04, r * 0.02)
		var length := r * (0.55 + 0.14 * sin(_time * 50.0 + side))
		draw_colored_polygon(PackedVector2Array([at + Vector2(-r * 0.12, 0), at + Vector2(r * 0.12, 0), at + Vector2(0, length)]), Color(0.35, 0.8, 1.0, 0.8))
		draw_colored_polygon(PackedVector2Array([at + Vector2(-r * 0.06, 0), at + Vector2(r * 0.06, 0), at + Vector2(0, length * 0.6)]), Color.WHITE)


## A steel war hammer with gold bands. Charged, it glows and small bolts run over it.
func _draw_hammer(r: float) -> void:
	var line := maxf(1.0, r * 0.03)
	if prop_charge > 0.01:
		draw_circle(Vector2(r * 0.78, 0), r * 0.62 * prop_charge, Color(0.35, 0.7, 1.0, 0.22))
		draw_circle(Vector2(r * 0.78, 0), r * 0.46 * prop_charge, Color(0.6, 0.88, 1.0, 0.35))
	draw_line(Vector2(-r * 0.14, 0), Vector2(r * 0.65, 0), Color("6b4226"), r * 0.11, true)
	for i in 4:
		draw_line(Vector2(r * (0.02 + i * 0.13), -r * 0.05), Vector2(r * (0.07 + i * 0.13), r * 0.05), Color("a87446"), line, true)
	draw_circle(Vector2(-r * 0.15, 0), r * 0.075, Color("e2b23a"))
	var head := PackedVector2Array([Vector2(r * 0.6, -r * 0.34), Vector2(r * 0.68, -r * 0.42), Vector2(r * 0.92, -r * 0.42), Vector2(r * 1.0, -r * 0.34), Vector2(r * 1.0, r * 0.34), Vector2(r * 0.92, r * 0.42), Vector2(r * 0.68, r * 0.42), Vector2(r * 0.6, r * 0.34)])
	draw_colored_polygon(head, Color("8f9db4").lerp(Color("e4f6ff"), prop_charge * 0.7))
	draw_rect(Rect2(Vector2(r * 0.86, -r * 0.34), Vector2(r * 0.14, r * 0.68)), Color(1, 1, 1, 0.25))
	for y: float in [-0.29, 0.21]:
		draw_rect(Rect2(Vector2(r * 0.6, r * y), Vector2(r * 0.4, r * 0.08)), Color("e2b23a"))
	head.append(head[0])
	draw_polyline(head, Color("3f4a60"), line * 1.3, true)
	if prop_charge > 0.4:
		var frame := int(_time * 18.0)
		for i in 3:
			var bolt := PackedVector2Array()
			for k in 5:
				var jag := fposmod(sin(float(frame * 7 + i * 31 + k * 13)) * 4375.85, 1.0) - 0.5
				bolt.append(Vector2(r * (0.55 + 0.25 * i + jag * 0.3), r * (-0.6 + 0.3 * k)))
			draw_polyline(bolt, Color(0.8, 0.96, 1.0, 0.9), line * 1.4, true)


func _ellipse(centre: Vector2, rx: float, ry: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 16:
		var a := i * TAU / 16.0
		points.append(centre + Vector2(cos(a) * rx, sin(a) * ry))
	return points


## Props point along +x from the hand.
func _draw_prop(r: float) -> void:
	match prop:
		Prop.SNIPER:
			_draw_sniper(r)
		Prop.SWORD:
			var blade := PackedVector2Array([Vector2(r * 0.12, -r * 0.06), Vector2(r * 0.95, -r * 0.04), Vector2(r * 1.08, 0), Vector2(r * 0.95, r * 0.04), Vector2(r * 0.12, r * 0.06)])
			draw_colored_polygon(blade, Color("dfe8f2"))
			draw_polyline(blade, Color("7a8aa0"), maxf(1.0, r * 0.035), true)
			draw_line(Vector2(r * 0.1, -r * 0.18), Vector2(r * 0.1, r * 0.18), Color("f6c026"), r * 0.08, true)
			draw_line(Vector2(-r * 0.1, 0), Vector2(r * 0.08, 0), Color("8a4b1f"), r * 0.11, true)
		Prop.HAMMER:
			_draw_hammer(r)
		Prop.FEATHER:
			# A long tickling feather: a thin quill with a soft pink vane.
			draw_line(Vector2(-r * 0.06, 0), Vector2(r * 1.0, -r * 0.04), Color("f4efe6"), r * 0.04, true)
			var vane := PackedVector2Array()
			for i in 9:
				var u := float(i) / 8.0
				vane.append(Vector2(r * (0.3 + 0.72 * u), -r * 0.03 - sin(u * PI) * r * 0.16))
			for i in range(8, -1, -1):
				var u := float(i) / 8.0
				vane.append(Vector2(r * (0.3 + 0.72 * u), -r * 0.03 + sin(u * PI) * r * 0.13))
			draw_colored_polygon(vane, Color("ff9ec7"))
			for i in 6:
				var x := r * (0.38 + i * 0.11)
				draw_line(Vector2(x, -r * 0.03), Vector2(x + r * 0.06, -r * 0.13), Color("ffd3e6"), maxf(1.0, r * 0.02), true)
		Prop.WAND:
			draw_line(Vector2(-r * 0.05, 0), Vector2(r * 0.6, 0), Palette.TEXT_DARK, r * 0.08, true)
			draw_line(Vector2(r * 0.48, 0), Vector2(r * 0.6, 0), Color.WHITE, r * 0.08, true)
			_draw_star(Vector2(r * 0.7, 0), r * 0.22, Palette.ACCENT)


## Bolt-action sniper rifle: stock to the shoulder, scope, long barrel, muzzle brake.
func _draw_sniper(r: float) -> void:
	var metal := Color("2c3038")
	var metal_light := Color("4b525e")
	var furniture := Color("5a4a36")
	var furniture_dark := Color("3e3224")
	var line := maxf(1.0, r * 0.03)
	# Stock, reaching back to the shoulder.
	var stock := PackedVector2Array([Vector2(-r * 0.62, -r * 0.06), Vector2(-r * 0.04, -r * 0.08), Vector2(r * 0.02, r * 0.05), Vector2(-r * 0.3, r * 0.07), Vector2(-r * 0.62, r * 0.17)])
	draw_colored_polygon(stock, furniture)
	draw_line(Vector2(-r * 0.62, -r * 0.06), Vector2(-r * 0.62, r * 0.17), furniture_dark, r * 0.06, true)
	draw_line(Vector2(-r * 0.5, -r * 0.03), Vector2(-r * 0.12, -r * 0.05), Color(furniture.lightened(0.25), 0.7), line, true)
	# Pistol grip and trigger guard under the hand.
	draw_colored_polygon(PackedVector2Array([Vector2(-r * 0.02, r * 0.02), Vector2(r * 0.09, r * 0.02), Vector2(r * 0.04, r * 0.2), Vector2(-r * 0.06, r * 0.18)]), furniture_dark)
	draw_arc(Vector2(r * 0.15, r * 0.06), r * 0.06, 0.0, PI, 8, metal, line, true)
	# Receiver, bolt handle and the forend.
	draw_rect(Rect2(Vector2(-r * 0.04, -r * 0.1), Vector2(r * 0.5, r * 0.14)), metal)
	draw_line(Vector2(-r * 0.02, -r * 0.09), Vector2(r * 0.44, -r * 0.09), metal_light, line, true)
	draw_line(Vector2(r * 0.12, -r * 0.02), Vector2(r * 0.16, r * 0.12), metal_light, r * 0.04, true)
	draw_circle(Vector2(r * 0.16, r * 0.13), r * 0.035, metal_light)
	draw_rect(Rect2(Vector2(r * 0.44, -r * 0.09), Vector2(r * 0.38, r * 0.12)), furniture)
	# Long barrel and muzzle brake.
	draw_line(Vector2(r * 0.8, -r * 0.04), Vector2(r * 1.38, -r * 0.04), metal, r * 0.065, true)
	draw_line(Vector2(r * 0.8, -r * 0.055), Vector2(r * 1.38, -r * 0.055), metal_light, line * 0.7, true)
	draw_rect(Rect2(Vector2(r * 1.34, -r * 0.085), Vector2(r * 0.12, r * 0.09)), metal)
	draw_line(Vector2(r * 1.38, -r * 0.085), Vector2(r * 1.38, r * 0.005), Color(0, 0, 0, 0.5), line * 0.7, true)
	# Folded bipod under the forend.
	draw_line(Vector2(r * 0.74, r * 0.04), Vector2(r * 1.02, r * 0.06), metal, line * 1.2, true)
	# Scope on two mounts, with a blue lens.
	draw_rect(Rect2(Vector2(r * 0.08, -r * 0.16), Vector2(r * 0.05, r * 0.07)), metal)
	draw_rect(Rect2(Vector2(r * 0.32, -r * 0.16), Vector2(r * 0.05, r * 0.07)), metal)
	draw_rect(Rect2(Vector2(r * 0.0, -r * 0.27), Vector2(r * 0.5, r * 0.11)), metal)
	draw_rect(Rect2(Vector2(r * 0.42, -r * 0.3), Vector2(r * 0.1, r * 0.17)), metal)
	draw_rect(Rect2(Vector2(-r * 0.06, -r * 0.29), Vector2(r * 0.08, r * 0.15)), metal)
	draw_line(Vector2(r * 0.02, -r * 0.255), Vector2(r * 0.42, -r * 0.255), metal_light, line, true)
	draw_rect(Rect2(Vector2(r * 0.5, -r * 0.28), Vector2(r * 0.025, r * 0.13)), Color("3d7bd9"))
	draw_circle(Vector2(r * 0.31, -r * 0.13), r * 0.03, metal_light)


func _draw_star(centre: Vector2, outer: float, color: Color) -> void:
	var points := PackedVector2Array()
	for i in 10:
		var rr := outer if i % 2 == 0 else outer * 0.45
		var a := -PI / 2.0 + i * PI / 5.0
		points.append(centre + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(points, color)
