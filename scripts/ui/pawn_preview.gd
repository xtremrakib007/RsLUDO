class_name PawnPreview
extends Control
## Shows one pawn character inside normal UI layouts (lobby, welcome screen).

var seat: int = 0
## Shop design to wear (Rewards.PAWN_STYLES).
var style: String = "classic":
	set(value):
		style = value
		if _token != null:
			_token.style = value
var _token: PawnToken


func _init(p_seat: int = 0, p_style: String = "classic") -> void:
	seat = p_seat
	style = p_style
	custom_minimum_size = Vector2(88, 100)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_token = PawnToken.new()
	_token.seat = seat
	_token.style = style
	add_child(_token)
	resized.connect(_place)
	_place()


func _place() -> void:
	_token.radius = minf(size.x, size.y) * 0.4
	_token.position = size * 0.5
