class_name BoardTheme
extends RefCounted
## The colours a board is drawn with (see Rewards.BOARD_THEMES), and the small ornament in
## its yards. Looks only: the players' own colours never change, so every theme plays the same.

## The original look. Every other theme has the same parts.
const CLASSIC := {
	"frame": Color("07101f"), "frame_edge": Color("d6b66c"), "rim": Color("b88a3b"), "rim_light": Color("fff0bd"),
	"bevel": Color("111d32"), "bevel_edge": Color("6c5734"), "floor": Color("101c30"), "line": Color("f6dfaa"), "stud": Color("8d642d"),
	"tile": Color("f0eee7"), "tile_edge": Color("b89a60"), "star": Color("a9823f"),
	"trim": Color("e4c47d"), "well": Color("f5f0e4"), "well_edge": Color("fff0c7"), "well_line": Color("a98549"),
	"slot": Color("e5e0d5"), "slot_light": Color("fff7df"), "slot_shade": Color("927344"),
	"middle": Color("14243b"), "middle_edge": Color("e3c27a"), "middle_line": Color("f8e3b0"), "ring": Color("fff0c5"), "knob": Color("e6c47b"), "knob_light": Color("fff4d6"),
	"empty": Color("d9d6cc"),
	"squares": [Color("fde8b0"), Color("c8ecd9"), Color("cfe3fb"), Color("f8d2df"), Color("e4d8f7")],
	"squares_frame": Palette.BOARD_FRAME, "number": Palette.TEXT_DARK,
	"ornament": "",
}

static var _made: Dictionary = {}


static func colors(theme_id: String) -> Dictionary:
	if not _made.has(theme_id):
		_made[theme_id] = _make(theme_id)
	return _made[theme_id]


static func _make(theme_id: String) -> Dictionary:
	match theme_id:
		"wood":
			return _from(Color("3a2212"), Color("9a6431"), Color("f0cf98"), Color("f4e1c1"), Color("ecd3a8"), Color("96602c"),
				[Color("f3dcb4"), Color("e6c595"), Color("eed2a6"), Color("dcb884"), Color("f7e6c8")], "grain")
		"candy":
			return _from(Color("7a2461"), Color("f27bb8"), Color("ffe3f3"), Color("fff3f9"), Color("ffe1f0"), Color("e85fa6"),
				[Color("ffd3e8"), Color("d5f3ea"), Color("fff0c2"), Color("d9e4ff"), Color("ecd9ff")], "dots")
		"ice":
			return _from(Color("0c3553"), Color("62b4dc"), Color("eafaff"), Color("eef9ff"), Color("d8f0fb"), Color("3f97c9"),
				[Color("e3f6ff"), Color("c9e9fa"), Color("d8f3f1"), Color("dbe4fb"), Color("f1fbff")], "snow")
		"night":
			var night := _from(Color("05070f"), Color("6573c9"), Color("ccd6ff"), Color("333d6b"), Color("232b52"), Color("ffd65a"),
				[Color("36407a"), Color("2c3a6b"), Color("43407c"), Color("2f4a74"), Color("3d3569")], "stars")
			# Dark squares: light numbers, and empty yards that stay dark.
			night.number = Color("e6ebff")
			night.empty = Color("48527f")
			night.slot = Color("39437a")
			night.slot_light = Color("7f8cd6")
			return night
		"festival":
			return _from(Color("5c0f33"), Color("ef9a22"), Color("ffeab0"), Color("fff6de"), Color("ffe7b3"), Color("d3265f"),
				[Color("ffe19a"), Color("ffc9b0"), Color("fbd0e0"), Color("fff0c4"), Color("d7efc6")], "petals")
	return CLASSIC


## Fills in every part from the few colours that make a theme.
static func _from(frame: Color, rim: Color, light: Color, tile: Color, well: Color, star: Color, squares: Array, ornament: String) -> Dictionary:
	return {
		"frame": frame, "frame_edge": rim.lightened(0.2), "rim": rim, "rim_light": light,
		"bevel": frame.lightened(0.05), "bevel_edge": rim.darkened(0.4), "floor": frame.lightened(0.04), "line": light, "stud": rim.darkened(0.3),
		"tile": tile, "tile_edge": rim.lerp(tile, 0.35), "star": star,
		"trim": light.lerp(rim, 0.35), "well": well, "well_edge": light, "well_line": rim.darkened(0.1),
		"slot": well.darkened(0.07), "slot_light": well.lightened(0.6), "slot_shade": rim.darkened(0.2),
		"middle": frame.lightened(0.06), "middle_edge": rim.lightened(0.2), "middle_line": light, "ring": light, "knob": rim.lightened(0.15), "knob_light": light,
		"empty": tile.darkened(0.14),
		"squares": squares, "squares_frame": frame.lightened(0.08), "number": Palette.TEXT_DARK,
		"ornament": ornament,
	}


## The theme's small ornament, `r` in size. Classic has none.
static func draw_ornament(canvas: CanvasItem, colors_used: Dictionary, centre: Vector2, r: float) -> void:
	var ink := Color(colors_used.star, 0.75)
	match str(colors_used.ornament):
		"grain":
			# Growth rings of cut wood.
			for i in 3:
				canvas.draw_arc(centre, r * (0.3 + 0.32 * i), 0.4 * i, 0.4 * i + 5.2, 20, Color(ink, 0.5), maxf(1.0, r * 0.12), true)
		"dots":
			for i in 5:
				var angle := TAU * i / 5.0 - PI / 2.0
				canvas.draw_circle(centre + Vector2(cos(angle), sin(angle)) * r * 0.62, r * 0.27, Color(ink, 0.55 if i % 2 == 0 else 0.35))
			canvas.draw_circle(centre, r * 0.24, Color(colors_used.rim_light))
		"snow":
			for i in 6:
				var out := Vector2.from_angle(TAU * i / 6.0)
				canvas.draw_line(centre, centre + out * r, ink, maxf(1.0, r * 0.12), true)
				for turn in [-0.6, 0.6]:
					canvas.draw_line(centre + out * r * 0.55, centre + out * r * 0.55 + out.rotated(turn) * r * 0.35, ink, maxf(1.0, r * 0.1), true)
		"stars":
			var points := PackedVector2Array()
			for i in 8:
				points.append(centre + Vector2.from_angle(TAU * i / 8.0) * r * (1.0 if i % 2 == 0 else 0.3))
			canvas.draw_colored_polygon(points, ink)
		"petals":
			for i in 8:
				var out := Vector2.from_angle(TAU * i / 8.0)
				var side := out.orthogonal() * r * 0.2
				canvas.draw_colored_polygon(PackedVector2Array([centre + out * r * 0.2, centre + out * r * 0.6 + side, centre + out * r, centre + out * r * 0.6 - side]), Color(colors_used.star if i % 2 == 0 else colors_used.rim, 0.8))
			canvas.draw_circle(centre, r * 0.2, Color(colors_used.rim))
