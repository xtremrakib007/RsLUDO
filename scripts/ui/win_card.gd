class_name WinCard
extends Control
## The picture players share after a win: the winner on their board, the result and
## where to play. Only the winner's name is on it, never the other players'.

const SIZE := Vector2(1080, 1350)
const BOARD := Rect2(230, 215, 620, 620)

var _config: MatchConfig
var _ranking: Array[int]


func _init(config: MatchConfig, ranking: Array[int]) -> void:
	_config = config
	_ranking = ranking
	size = SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Is this a win to share? Yours when it is clear which seat you have; in pass and play,
## that of any person on this phone.
static func is_win(config: MatchConfig, ranking: Array[int], owner_clear: bool) -> bool:
	if config == null or ranking.is_empty():
		return false
	if not owner_clear:
		return not config.is_bot(ranking[0])
	if config.team_mode:
		return config.team_for_seat(config.owner_seat) == config.team_for_seat(ranking[0])
	return ranking[0] == config.owner_seat


## Whose picture it is: you, also when your partner in Team Up got home first.
static func hero(config: MatchConfig, ranking: Array[int], owner_clear: bool) -> LudoPlayer:
	return config.player_at_seat(config.owner_seat if owner_clear else ranking[0])


static func headline(config: MatchConfig, ranking: Array[int], owner_clear: bool) -> String:
	return "%s WINS!" % hero(config, ranking, owner_clear).display_name.to_upper()


static func result_line(config: MatchConfig) -> String:
	if config.team_mode:
		return "Team Up winner"
	return "1st of %d players" % config.player_count()


## The words sent along with the picture.
static func message(config: MatchConfig, ranking: Array[int], owner_clear: bool, url: String) -> String:
	var who := "I" if owner_clear else hero(config, ranking, owner_clear).display_name
	var game := config.game_title()
	var what := "a Team Up match" if config.team_mode else "a %d player match" % config.player_count()
	return Language.say("%s won %s of %s in RS Ludo! Can you beat %s? Play free: %s" % [who, what, game, "me" if owner_clear else "that", url])


## Makes the picture. `host` must be in the scene; null where nothing can be drawn.
static func render(host: Node, config: MatchConfig, ranking: Array[int], owner_clear: bool) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var viewport := SubViewport.new()
	viewport.size = Vector2i(SIZE)
	viewport.disable_3d = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var card := WinCard.new(config, ranking)
	card._build(owner_clear)
	viewport.add_child(card)
	host.add_child(viewport)
	# The board and the texts settle over a few frames.
	for i in 6:
		await host.get_tree().process_frame
		if not is_instance_valid(viewport) or not host.is_inside_tree():
			return null
	await RenderingServer.frame_post_draw
	if not is_instance_valid(viewport):
		return null
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	return image


func _build(owner_clear: bool) -> void:
	var winner := hero(_config, _ranking, owner_clear)
	_line("RS LUDO", 45, 130, 104, Palette.GOLD_TOP)
	var board: Control
	var seats: Array[int] = _config.seats()
	if _config.mode_id == SnakesLaddersMode.ID:
		var snakes := SnlBoardView.new()
		var played: Dictionary = OnlineService.room_snapshot.get("state", {}).get("board", {}) if AppState.last_match_online else {}
		snakes.setup(SnlBoards.get_board(str(played.get("id", _config.board_id))), seats)
		board = snakes
	else:
		var ludo := BoardView.for_count(_config.player_count())
		ludo.setup(seats)
		board = ludo
	board.call("set_theme_look", AppState.board_theme)
	board.position = BOARD.position
	board.size = BOARD.size
	add_child(board)
	# The match is over: only the winner stands on the board.
	board.ready.connect(func() -> void:
		for child in board.get_children():
			if child is PawnToken:
				child.hide())
	var pawn := PawnPreview.new(winner.seat, winner.look)
	pawn.position = Vector2(SIZE.x * 0.5 - 250, 290)
	pawn.size = Vector2(500, 500)
	add_child(pawn)
	_line(headline(_config, _ranking, owner_clear), 870, 140, 112, Color.WHITE)
	_line(result_line(_config), 1005, 70, 54, Palette.GOLD_TOP)
	_line(_config.game_title(), 1072, 56, 40, Color("c9d6ff"))
	_line("Can you beat me? Play free:" if owner_clear else "Can you do it too? Play free:", 1175, 52, 38, Color("3a2300"))
	_line(InviteLink.base_url().trim_prefix("https://").trim_suffix("/"), 1225, 62, 46, Color("3a2300"))


## One centred line, made smaller until it fits.
func _line(text: String, top: float, height: float, font_size: int, color: Color) -> void:
	var font := UIKit.title_font()
	var fits := font_size
	while fits > 24 and font.get_string_size(Language.say(text), HORIZONTAL_ALIGNMENT_LEFT, -1, fits).x > SIZE.x - 130.0:
		fits -= 4
	var label := UIKit.title(text, fits, color, HORIZONTAL_ALIGNMENT_CENTER)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.position = Vector2(50, top)
	label.size = Vector2(SIZE.x - 100, height)
	add_child(label)


func _draw() -> void:
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(SIZE.x, 0), SIZE, Vector2(0, SIZE.y)]), PackedColorArray([Color("2b3f9e"), Color("2b3f9e"), Color("0b1238"), Color("0b1238")]))
	var middle := BOARD.get_center()
	for i in 16:
		var angle := TAU * i / 16.0
		draw_colored_polygon(PackedVector2Array([middle, middle + Vector2.from_angle(angle) * 1300, middle + Vector2.from_angle(angle + TAU / 32.0) * 1300]), Color(1.0, 0.86, 0.45, 0.10))
	# Confetti, the same on every picture.
	var dice := RandomNumberGenerator.new()
	dice.seed = 7
	for i in 90:
		var at := Vector2(dice.randf_range(40, SIZE.x - 40), dice.randf_range(40, 1130))
		draw_set_transform(at, dice.randf() * TAU)
		draw_rect(Rect2(-9, -5, 18, 10), Color(Palette.seat_color(i % 4).lightened(0.2), 0.9))
	draw_set_transform(Vector2.ZERO)
	draw_style_box(UIKit.flat_style(Palette.GOLD_TOP, 36), Rect2(60, 1160, SIZE.x - 120, 140))
	draw_style_box(UIKit.flat_style(Color(0, 0, 0, 0), 0, Palette.GOLD_TOP, 14), Rect2(Vector2.ZERO, SIZE))
