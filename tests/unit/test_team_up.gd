extends "res://tests/test_case.gd"
## Team Up: Classic Ludo played 2 vs 2. Partners sit opposite (Red+Yellow against
## Green+Blue), never capture each other, a finished partner keeps rolling to move
## the other partner's pawns, and the team wins when both partners are home.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const GameScreenScript := preload("res://scripts/ui/screens/game_screen.gd")
const ResultScreenScript := preload("res://scripts/ui/screens/result_screen.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const FINISH := BoardLayout.FINISH_PROGRESS


func _team_match(bots: int = 0) -> LocalMatch:
	var config := MatchConfig.create(ClassicMode.ID, 4, bots)
	config.team_mode = true
	return LocalMatch.new(config, Dice.new(5))


func _roll(m: LocalMatch, value: int) -> Array[GameEvent]:
	m.dice.queue_rolls([value] as Array[int])
	return m.roll()


func _move_pawn(m: LocalMatch, seat: int, pawn: int) -> Array[GameEvent]:
	for candidate in m.legal_moves():
		if candidate.seat == seat and candidate.pawn == pawn:
			return m.move(candidate)
	fail("seat %d pawn %d has no legal move" % [seat, pawn])
	return [] as Array[GameEvent]


func _texts(node: Node, out: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	if node is Label:
		out.append((node as Label).text)
	elif node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_texts(child, out)
	return out


func _has_text(node: Node, text: String) -> bool:
	for value in _texts(node):
		if value.contains(text):
			return true
	return false


func test_new_matches_protect_partners_by_default() -> void:
	assert_false(MatchConfig.new().friendly_capture, "partners cannot capture each other unless turned on")


func test_partner_is_opposite_seat() -> void:
	var m := _team_match()
	assert_eq(m.state.partner_of(0), 2)
	assert_eq(m.state.partner_of(3), 1)
	assert_true(m.state.same_team(0, 2))
	assert_false(m.state.same_team(0, 1))
	var classic := LocalMatch.new(MatchConfig.create(ClassicMode.ID, 4))
	assert_eq(classic.state.partner_of(0), -1, "classic has no partners")


func test_landing_on_partner_does_not_capture_but_opponent_is_captured() -> void:
	var m := _team_match()
	m.state.set_pawn_progress(2, 0, 41)  # Yellow on track 15
	m.state.set_pawn_progress(0, 0, 12)
	_roll(m, 3)
	var events := _move_pawn(m, 0, 0)
	assert_eq(GameEvent.count(events, GameEvent.Type.PAWN_CAPTURED), 0, "partner safe")
	assert_eq(m.state.pawn_progress(2, 0), 41)
	var m2 := _team_match()
	m2.state.set_pawn_progress(1, 0, 2)  # Green on track 15
	m2.state.set_pawn_progress(0, 0, 12)
	_roll(m2, 3)
	events = _move_pawn(m2, 0, 0)
	assert_eq(GameEvent.count(events, GameEvent.Type.PAWN_CAPTURED), 1, "opponent captured")


func test_classic_four_player_still_captures_everyone() -> void:
	var m := LocalMatch.new(MatchConfig.create(ClassicMode.ID, 4), Dice.new(5))
	m.state.set_pawn_progress(2, 0, 41)
	m.state.set_pawn_progress(0, 0, 12)
	_roll(m, 3)
	var events := _move_pawn(m, 0, 0)
	assert_eq(GameEvent.count(events, GameEvent.Type.PAWN_CAPTURED), 1, "no teams in classic")


func test_finished_partner_keeps_rolling_and_moves_partner_pawns() -> void:
	var m := _team_match()
	for pawn in 3:
		m.state.set_pawn_progress(0, pawn, FINISH)
	m.state.set_pawn_progress(0, 3, 55)
	_roll(m, 1)
	var events := _move_pawn(m, 0, 3)
	assert_eq(GameEvent.count(events, GameEvent.Type.GAME_OVER), 0, "one partner home is not a win")
	assert_eq(m.state.current_seat(), 1, "turn passes on")
	# Green, Yellow and Blue roll a 3 with every pawn in base: no moves.
	for i in 3:
		_roll(m, 3)
	assert_eq(m.state.current_seat(), 0, "Red still gets turns after finishing")
	assert_eq(m.state.moving_seat(0), 2, "Red moves Yellow's pawns")
	_roll(m, 6)
	var moves := m.legal_moves()
	assert_eq(moves.size(), 4)
	for move in moves:
		assert_eq(move.seat, 2, "only Yellow pawns can move")
	_move_pawn(m, 2, 1)
	assert_eq(m.state.pawn_progress(2, 1), 0, "Red brought a Yellow pawn out")


func test_team_wins_when_both_partners_home_and_ranks_first() -> void:
	var m := _team_match()
	for pawn in 4:
		m.state.set_pawn_progress(0, pawn, FINISH)
	m.state.finish_order.append(0)
	for pawn in 4:
		m.state.set_pawn_progress(3, pawn, 40)  # Blue far along
	for pawn in 3:
		m.state.set_pawn_progress(2, pawn, FINISH)
	m.state.set_pawn_progress(2, 3, 54)
	_roll(m, 2)  # Red's turn: moves Yellow's last pawn home
	var events := _move_pawn(m, 2, 3)
	var over := GameEvent.first(events, GameEvent.Type.GAME_OVER)
	assert_not_null(over, "both partners home wins")
	if over != null:
		assert_eq(over.data["winner"], 0)
		var ranking: Array = over.data["ranking"]
		assert_eq(ranking.slice(0, 2), [0, 2], "both partners first")


func test_bot_does_not_fear_its_partner() -> void:
	var m := _team_match()
	var rules := m.rules
	# Yellow pawn 3 squares behind track 20: a threat in classic, not in Team Up.
	m.state.set_pawn_progress(2, 0, 43)  # track 17
	assert_eq(LudoBot.danger(m.state, rules, 0, 20), 0.0, "partner is no danger")
	var classic := MatchState.create([0, 1, 2, 3] as Array[int])
	classic.set_pawn_progress(2, 0, 43)
	assert_true(LudoBot.danger(classic, rules, 0, 20) > 0.0, "same pawn is a danger in classic")


func test_bot_helper_moves_partner_pawn() -> void:
	var m := _team_match(3)
	for pawn in 4:
		m.state.set_pawn_progress(0, pawn, FINISH)
	m.state.finish_order.append(0)
	m.state.set_pawn_progress(2, 0, 10)
	_roll(m, 4)
	var move := LudoBot.choose_move(m.state, m.rules, m.legal_moves())
	assert_not_null(move)
	assert_eq(move.seat, 2)


func test_online_snapshot_with_team_is_parsed() -> void:
	var state := MatchState.create([0, 1, 2, 3] as Array[int], true, {0: 0, 1: 1, 2: 0, 3: 1}, false)
	assert_true(state.team_mode)
	assert_eq(state.partner_of(1), 3)


func test_online_team_up_choice_is_four_players() -> void:
	assert_eq(OnlineScreenScript.next_action("4", "team_up"), {"kind": "quick", "count": 4, "team": true})
	assert_eq(OnlineScreenScript.room_choice("4", "team_up"), {"count": 4, "team": true})
	assert_eq(OnlineScreenScript.room_choice("3", "team_up"), {"count": 3, "team": false})


func test_result_line_says_whether_your_team_won() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 4, 3)
	config.team_mode = true
	assert_eq(ResultScreenScript.team_result_text(config, [2, 0, 1, 3] as Array[int], true), "You and your partner won!")
	assert_eq(ResultScreenScript.team_result_text(config, [1, 3, 0, 2] as Array[int], true), "Your team lost this time")
	assert_eq(ResultScreenScript.team_result_text(config, [1, 3, 0, 2] as Array[int], false), "", "pass and play: no 'you'")
	config.team_mode = false
	assert_eq(ResultScreenScript.team_result_text(config, [1, 3, 0, 2] as Array[int], true), "")


func test_helping_hint_names_partner() -> void:
	assert_eq(GameScreenScript.helping_text("Yellow Player", 4), "Help your partner: tap one of Yellow Player's glowing pawns to move it 4")


func test_team_up_tile_opens_classic_with_team_up_on() -> void:
	AppState.pending_mode_id = ClassicMode.ID
	AppState.pending_team_mode = true
	var scene: PackedScene = load(SceneRouterScript.SCREENS["player_select"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_true(_has_text(screen, "TEAM UP: ON"), "Team Up already on")
	assert_false(AppState.pending_team_mode, "flag used once")
	screen.queue_free()
	await tree.process_frame
	screen = scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_true(_has_text(screen, "TEAM UP: OFF"), "Classic tile opens with Team Up off")
	screen.queue_free()
	await tree.process_frame
