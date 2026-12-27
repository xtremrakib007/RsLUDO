class_name PawnPreview
extends Control
## Shows one pawn character inside normal UI layouts (lobby, welcome screen).

var seat: int = 0
var look: String = "classic":
	set(value):
		look = value
		if _token != null:
			_token.look = value
var _token: PawnToken


func _init(p_seat: int = 0, p_look: String = "classic") -> void:
	seat = p_seat
	look = p_look
	custom_minimum_size = Vector2(88, 100)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_token = PawnToken.new()
	_token.seat = seat
	_token.look = look
	add_child(_token)
	resized.connect(_place)
	_place()


## Shows the token you wear now.
func wear_token() -> void:
	look = AppState.token_look


func _place() -> void:
	_token.radius = minf(size.x, size.y) * 0.4
	_token.position = size * 0.5
