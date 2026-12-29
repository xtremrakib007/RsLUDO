extends "res://scripts/ui/screens/game_screen.gd"
## The first-match lesson: a real board, dice and rules, with the dice values chosen in
## advance, so a new player brings a pawn out, captures one, stands on a star and brings
## the last pawn home in about a minute. Nothing here is saved or counted as a match.

const YOU := 0
const BUDDY := 2
## Every roll in order. The 5 and the first 3 are Buddy's.
const ROLLS: Array[int] = [6, 2, 5, 4, 2, 3, 3]
## Your five rolls: what to say before the roll, and before the move.
const STEPS := [
	["You are Red. Tap the dice to roll it.", "A 6! Only a 6 brings a pawn out. Tap the glowing pawn."],
	["A 6 also gives you another roll. Roll again!", "You rolled 2. Tap your pawn to move it 2 squares."],
	["Buddy's pawn is 4 squares ahead of you. Roll to catch it!", "A 4! Tap your pawn to land on Buddy's pawn."],
	["Caught! Buddy's pawn goes back, and you get another roll.", "The star is a safe square: nobody can catch you there. Tap your pawn."],
	["Now the end of a game. Three of your pawns are home, and the last one needs exactly 3.", "Exactly 3! Tap your pawn to bring it home."],
]
const BUDDY_TEXTS := [
	"Buddy's turn. Everyone moves the same way around the board.",
	"Buddy's turn. All of Buddy's pawns are back in the base, so only a 6 helps.",
]
## Buddy's pawn starts one square past your start, so it runs ahead of you.
const BUDDY_START := 27
const READ_SECONDS := 1.8

## Which of your rolls the lesson is at.
var step := 0
var _buddy_turns := 0
var _pointer: TutorialPointer


func build() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2, 1)
	config.player_at_seat(YOU).display_name = "You"
	config.player_at_seat(BUDDY).display_name = "Buddy"
	# A match waiting to be continued stays as it is.
	AppState.match_config = config
	AppState.resume_match = {}
	super.build()


func _setup_match(default_mode_id: String) -> void:
	_online = false
	_watching = false
	super._setup_match(default_mode_id)


func _build_board() -> void:
	local_match.dice.queue_rolls(ROLLS)
	local_match.state.set_pawn_progress(BUDDY, 0, BUDDY_START)
	super._build_board()


func _finish_setup() -> void:
	_pointer = TutorialPointer.new()
	super._finish_setup()
	add_child(_pointer)
	move_child(_pointer, _pause_layer.get_index())


## You sit at the bottom left, as in online matches.
func _your_side_seat() -> int:
	return YOU


func _keeps_match() -> bool:
	return false


func _autosave() -> void:
	pass


func _subtitle() -> String:
	return "Learn to play in one minute"


## The hint bar is the teacher here: always shown, bigger, with the way out next to it.
func _dice_panel() -> Control:
	var panel := super._dice_panel()
	panel.visible = true
	# The same height for one line or three, so the board never changes size.
	panel.custom_minimum_size.y = 128
	_hint_label.add_theme_font_size_override("font_size", 23)
	var skip := UIKit.button("SKIP", UIKit.ButtonKind.GHOST, 56)
	skip.name = "SkipLesson"
	skip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	skip.pressed.connect(handle_back)
	_hint_label.get_parent().get_parent().add_child(skip)
	return panel


# --- The lesson ----------------------------------------------------------

func _after_events() -> void:
	_refresh_ui()
	_pointer.clear()
	var state := local_match.state
	if state.phase == MatchState.Phase.GAME_OVER:
		_say("You won! Bring all four pawns home first and you win the match.")
		_finish_lesson()
		return
	if state.current_seat() == BUDDY:
		if state.phase == MatchState.Phase.AWAITING_ROLL:
			_buddy_roll()
		else:
			_bot_move(local_match.legal_moves())
		return
	if state.phase == MatchState.Phase.AWAITING_ROLL:
		if step == STEPS.size() - 1:
			_jump_to_the_end()
		_say(STEPS[step][0])
		_start_dice_pulse()
		_pointer.point_at(func() -> Vector2: return _dice_button.position + Vector2(_dice_button.size.x * 0.5, 0.0))
		return
	_say(STEPS[step][1])
	_set_selectable([Vector2i(YOU, 0)] as Array[Vector2i])
	var target := board._progress_point(YOU, local_match.legal_moves()[0].to)
	_pointer.point_at(
		func() -> Vector2: return _on_board(board.pawn_node(YOU, 0).position - Vector2(0.0, board.cell_size() * 1.1)),
		func() -> Vector2: return _on_board(board.grid_to_local(target)),
		func() -> float: return board.cell_size() * 0.62)


func _on_board(point: Vector2) -> Vector2:
	return board.global_position - global_position + point


func _say(text: String) -> void:
	_hint_label.text = text


func _buddy_roll() -> void:
	_busy = true
	_say(BUDDY_TEXTS[mini(_buddy_turns, BUDDY_TEXTS.size() - 1)])
	_buddy_turns += 1
	# Time to read it before the dice moves.
	await _wait(READ_SECONDS)
	while is_paused():
		await get_tree().process_frame
	_busy = false
	_roll_turn()


func _on_dice_pressed() -> void:
	if not _busy:
		_pointer.clear()
	super._on_dice_pressed()


func _on_pawn_tapped(seat: int, pawn: int) -> void:
	# All four pawns could come out with a 6; the lesson follows the first one.
	if pawn == 0:
		super._on_pawn_tapped(seat, pawn)


func _perform_move(chosen: LudoMove) -> void:
	_pointer.clear()
	if chosen.seat == YOU:
		step += 1
	super._perform_move(chosen)


## The last step of the lesson is the last move of a match.
func _jump_to_the_end() -> void:
	var state := local_match.state
	for pawn in range(1, BoardLayout.PAWNS_PER_PLAYER):
		state.set_pawn_progress(YOU, pawn, BoardLayout.FINISH_PROGRESS)
	state.set_pawn_progress(YOU, 0, BoardLayout.FINISH_PROGRESS - 3)
	_sync_board()
	_refresh_ui()


func _finish_lesson() -> void:
	var coins := AppState.finish_tutorial()
	await _wait(1.0)
	var popup := PopupCard.new()
	popup.name = "LessonDone"
	popup.box.add_child(UIKit.title("You know Ludo!", 34, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	if coins > 0:
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_child(UIKit.coin_icon(40))
		row.add_child(UIKit.title("+%d coins" % coins, 28))
		popup.box.add_child(row)
	popup.box.add_child(UIKit.label("Roll a 6 to come out, catch pawns, rest on stars, and bring all four home first.", 19, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	popup.add_button("PLAY A MATCH", UIKit.ButtonKind.PRIMARY, func() -> void:
		AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 2}
		_leave("play")).name = "PlayMatch"
	popup.add_button("HOME", UIKit.ButtonKind.GHOST, _leave.bind("home")).name = "Home"
	popup.closed.connect(_leave.bind("home"))
	add_child(popup)


func _leave(screen: String) -> void:
	SceneRouter.goto(screen)


## Back, the pause button and SKIP ask first.
func handle_back() -> void:
	if local_match.state.phase == MatchState.Phase.GAME_OVER:
		_leave("home")
		return
	var popup := PopupCard.new()
	popup.name = "LeaveLesson"
	popup.box.add_child(UIKit.title("Leave the lesson?", 30, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	popup.box.add_child(UIKit.label("You can open it again any time: tap Rules on the home screen.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	popup.add_button("KEEP LEARNING", UIKit.ButtonKind.PRIMARY, popup.close).name = "KeepLearning"
	popup.add_button("LEAVE", UIKit.ButtonKind.GHOST, func() -> void:
		AppState.skip_tutorial()
		_leave("home")).name = "LeaveNow"
	add_child(popup)
