class_name GlossStyle
extends StyleBox
## Rounded panel or button face with a vertical gradient, a soft drop shadow,
## an optional raised "lip" along the bottom edge and a glossy top highlight.
## Drawn with polygons so it works with the Compatibility renderer on phones and web.

## Colour at the top and bottom of the face.
var top_color: Color = Color("2a3a72")
var bottom_color: Color = Color("17224a")
var radius: float = 24.0
var border_color: Color = Color(1, 1, 1, 0.12)
var border_width: float = 1.5
## Height of the darker strip under the face that makes a button look raised.
var lip: float = 0.0
var lip_color: Color = Color(0, 0, 0, 0.35)
## Strength of the white sheen on the upper half of the face (0 = none).
var gloss: float = 0.10
var shadow_color: Color = Color(0, 0, 0, 0.30)
var shadow_size: float = 10.0
var shadow_offset: Vector2 = Vector2(0, 6)

const SHADOW_STEPS := 5
const CORNER_SEGMENTS := 7


static func make(top: Color, bottom: Color, p_radius: float = 24.0, padding: float = 20.0) -> GlossStyle:
	var style := GlossStyle.new()
	style.top_color = top
	style.bottom_color = bottom
	style.radius = p_radius
	style.set_content_margin_all(padding)
	return style


func copy_style() -> GlossStyle:
	var s := GlossStyle.new()
	for prop in ["top_color", "bottom_color", "radius", "border_color", "border_width", "lip", "lip_color", "gloss", "shadow_color", "shadow_size", "shadow_offset"]:
		s.set(prop, get(prop))
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		s.set_content_margin(side, get_content_margin(side))
	return s


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	if rect.size.x <= 1.0 or rect.size.y <= 1.0:
		return
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	if shadow_size > 0.0 and shadow_color.a > 0.0:
		_shadow(to_canvas_item, rect, r)
	var face := rect
	if lip > 0.0:
		_fill(to_canvas_item, rect, r, lip_color, lip_color.darkened(0.15))
		_outline(to_canvas_item, rect, r, lip_color, 1.0)
		face = Rect2(rect.position, Vector2(rect.size.x, rect.size.y - lip))
	_fill(to_canvas_item, face, r, top_color, bottom_color)
	if gloss > 0.0:
		var inset := maxf(2.0, border_width + 1.0)
		var sheen := Rect2(face.position + Vector2(inset, inset), Vector2(face.size.x - inset * 2.0, face.size.y * 0.48))
		if sheen.size.x > 2.0 and sheen.size.y > 2.0:
			_fill(to_canvas_item, sheen, maxf(1.0, r - inset), Color(1, 1, 1, gloss), Color(1, 1, 1, 0.0))
	if border_width > 0.0 and border_color.a > 0.0:
		_outline(to_canvas_item, face.grow(-border_width * 0.5), maxf(0.0, r - border_width * 0.5), border_color, border_width)
	else:
		# A thin anti-aliased edge in the face colours keeps the curve smooth.
		_outline(to_canvas_item, face, r, Color(top_color, top_color.a * 0.6), 1.0)


## Soft shadow: looks like a few widening, fading copies of the shape stacked up,
## but is drawn as one shape plus rings around it, so the phone colours each pixel
## once instead of once per copy.
func _shadow(item: RID, rect: Rect2, r: float) -> void:
	# Each copy's own strength, then how dark the stack is from each ring outwards.
	var alphas: Array[float] = []
	for i in SHADOW_STEPS:
		var t := float(i + 1) / SHADOW_STEPS
		alphas.append(shadow_color.a * (1.0 - t * 0.8) / SHADOW_STEPS * 1.6)
	var outside: Array[float] = []
	for k in SHADOW_STEPS + 1:
		var clear := 1.0
		for i in range(k, SHADOW_STEPS):
			clear *= 1.0 - alphas[i]
		outside.append(1.0 - clear)
	var rings: Array[PackedVector2Array] = []
	for k in SHADOW_STEPS + 1:
		var grow := shadow_size * float(k) / SHADOW_STEPS
		var shape := rect.grow(grow).grow_side(SIDE_TOP, -grow * 0.6)
		shape.position += shadow_offset
		rings.append(_points(shape, r + grow))
	# Under the shape: every copy overlaps.
	var inner := Color(shadow_color, outside[0])
	var under := PackedColorArray()
	under.resize(rings[0].size())
	under.fill(inner)
	RenderingServer.canvas_item_add_polygon(item, rings[0], under)
	# Rings fading out to nothing at the widest copy.
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var count := rings[0].size()
	for k in SHADOW_STEPS:
		var a_in := outside[0] if k == 0 else outside[k]
		var a_out := outside[k + 1]
		var base := points.size()
		points.append_array(rings[k])
		points.append_array(rings[k + 1])
		for i in count:
			colors.append(Color(shadow_color, a_in))
		for i in count:
			colors.append(Color(shadow_color, a_out))
		for i in count:
			var j := (i + 1) % count
			indices.append_array([base + i, base + j, base + count + i, base + j, base + count + j, base + count + i])
	RenderingServer.canvas_item_add_triangle_array(item, indices, points, colors)


static func _points(rect: Rect2, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	r = minf(r, minf(rect.size.x, rect.size.y) * 0.5)
	var corners := [
		[rect.position + Vector2(rect.size.x - r, r), -PI * 0.5],
		[rect.position + Vector2(rect.size.x - r, rect.size.y - r), 0.0],
		[rect.position + Vector2(r, rect.size.y - r), PI * 0.5],
		[rect.position + Vector2(r, r), PI],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var start: float = corner[1]
		for i in CORNER_SEGMENTS + 1:
			var a := start + (PI * 0.5) * float(i) / CORNER_SEGMENTS
			pts.append(center + Vector2(cos(a), sin(a)) * r)
	return pts


func _fill(item: RID, rect: Rect2, r: float, top: Color, bottom: Color) -> void:
	var pts := _points(rect, r)
	var colors := PackedColorArray()
	colors.resize(pts.size())
	for i in pts.size():
		var t := clampf((pts[i].y - rect.position.y) / rect.size.y, 0.0, 1.0)
		colors[i] = top.lerp(bottom, t)
	RenderingServer.canvas_item_add_polygon(item, pts, colors)
	# Anti-aliased rim so edges stay smooth without multisampling.
	var rim := pts.duplicate()
	rim.append(pts[0])
	var rim_colors := colors.duplicate()
	rim_colors.append(colors[0])
	RenderingServer.canvas_item_add_polyline(item, rim, rim_colors, 1.0, true)


static func _outline(item: RID, rect: Rect2, r: float, color: Color, width: float) -> void:
	var pts := _points(rect, r)
	pts.append(pts[0])
	RenderingServer.canvas_item_add_polyline(item, pts, PackedColorArray([color]), width, true)
