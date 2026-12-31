extends "res://tests/test_case.gd"
## Capture animation rules from the brief: it plays only after a successful
## capture, the prop appears only during it, and never while walking.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _wait_seconds(seconds: float) -> void:
	await tree.create_timer(seconds).timeout


func _open_ludo(count: int) -> Node:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, count)
	var scene: PackedScene = load(SceneRouterScript.SCREENS["game"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func test_styles_are_random_and_do_not_repeat() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var seen := {}
	var previous := -1
	for i in 200:
		var style := CaptureAnimator.pick_style(rng, previous)
		assert_true(style >= 0 and style < CaptureAnimator.Style.size(), "style %d in range" % style)
		assert_true(style != previous, "style changes every capture")
		seen[style] = true
		previous = style
	assert_eq(seen.size(), CaptureAnimator.Style.size(), "every style gets used")


func test_each_style_routes_to_its_matching_impact_sound() -> void:
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.SNIPER), "Sniper", "sniper uses the rifle shot")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.SWORD), "Sword", "sword uses slash sound")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.HAMMER), "Hammer", "hammer uses bonk sound")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.KICK), "Kick", "kick uses the kick thump")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.SNEEZE), "Sneeze", "sneeze uses the ah-choo")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.CANNON), "Cannon", "cannon uses the fuse and boom")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.TICKLE), "Tickle", "tickle uses the giggles")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.ANVIL), "Anvil", "anvil uses the clang")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.ARMOR), "Armor", "the armour uses the energy beam")
	assert_eq(CaptureAnimator.impact_sound_for(CaptureAnimator.Style.SKY_HERO), "Sky Hero", "the flying hero uses the boom")


func test_funny_styles_are_in_the_random_pick() -> void:
	assert_eq(CaptureAnimator.Style.size(), 10, "six action captures and four funny ones")
	assert_eq(CaptureAnimator.STYLE_NAMES.size(), CaptureAnimator.Style.size(), "every style has a name")
	assert_eq(CaptureAnimator.STAND_OFF.size(), CaptureAnimator.Style.size(), "every style has a stand-off distance")
	for style in [CaptureAnimator.Style.SNEEZE, CaptureAnimator.Style.CANNON, CaptureAnimator.Style.TICKLE, CaptureAnimator.Style.ANVIL]:
		assert_true(CaptureAnimator.is_funny(style), "style %d is a funny capture" % style)
	for style in [CaptureAnimator.Style.SNIPER, CaptureAnimator.Style.SWORD, CaptureAnimator.Style.HAMMER, CaptureAnimator.Style.KICK, CaptureAnimator.Style.ARMOR, CaptureAnimator.Style.SKY_HERO]:
		assert_false(CaptureAnimator.is_funny(style), "style %d is a weapon capture" % style)


const BARE_HANDED := [CaptureAnimator.Style.KICK, CaptureAnimator.Style.SNEEZE, CaptureAnimator.Style.CANNON, CaptureAnimator.Style.ANVIL, CaptureAnimator.Style.ARMOR, CaptureAnimator.Style.SKY_HERO]


func test_each_weapon_style_has_its_own_prop() -> void:
	var props := {}
	for style in CaptureAnimator.Style.size():
		var prop := CaptureAnimator.prop_for(style)
		if BARE_HANDED.has(style):
			assert_eq(prop, PawnToken.Prop.NONE, "style %d is bare-handed" % style)
			continue
		assert_true(prop != PawnToken.Prop.NONE, "style %d shows a prop" % style)
		props[prop] = true
	assert_eq(props.size(), CaptureAnimator.Style.size() - BARE_HANDED.size(), "different prop per style that holds one")
	assert_eq(CaptureAnimator.prop_for(CaptureAnimator.Style.SNIPER), PawnToken.Prop.SNIPER, "the gun is a sniper rifle")
	assert_eq(CaptureAnimator.prop_for(CaptureAnimator.Style.TICKLE), PawnToken.Prop.FEATHER, "the tickle uses a feather")


## Runs one capture to the end, calling `sample` every frame. Returns the seconds it took.
func _run_capture(board: BoardView, attacker: PawnToken, victim: PawnToken, style: int, sample: Callable) -> float:
	var done := [false]
	var runner := func() -> void:
		await CaptureAnimator.play(board, attacker, victim, style, board.cell_size(), board.base_position(1, 0))
		done[0] = true
	var started := Time.get_ticks_msec()
	runner.call()
	while not done[0] and Time.get_ticks_msec() - started < 8000:
		sample.call()
		await tree.process_frame
	return (Time.get_ticks_msec() - started) / 1000.0


## Both pawns out on the track, a few squares from the victim's base, as in a real game.
func _place_on_track(board: BoardView, attacker: PawnToken, victim: PawnToken) -> void:
	var square := BoardLayout.cell_center(BoardLayout.track_cell(BoardLayout.start_index(1) + 4))
	attacker.position = board.grid_to_local(BoardLayout.cell_center(BoardLayout.track_cell(BoardLayout.start_index(1) + 1)))
	victim.position = board.grid_to_local(square)


func _effect_kinds(board: Node) -> Array:
	var kinds := []
	for child in board.get_children():
		if child is CaptureEffect:
			kinds.append((child as CaptureEffect).kind)
	return kinds


func test_prop_shows_only_during_the_capture_sequence() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	tree.root.add_child(board)
	await tree.process_frame
	var attacker := board.pawn_node(0, 0)
	var victim := board.pawn_node(1, 0)
	assert_eq(attacker.prop, PawnToken.Prop.NONE, "no prop before")
	for style in CaptureAnimator.Style.size():
		_place_on_track(board, attacker, victim)
		var seen := {"prop": false, "kick": false, "zoomed": false}
		var sample := func() -> void:
			if attacker.prop != PawnToken.Prop.NONE:
				seen["prop"] = true
			if attacker.kick > 0.0:
				seen["kick"] = true
			if board.scale != Vector2.ONE:
				seen["zoomed"] = true
		var seconds := await _run_capture(board, attacker, victim, style, sample)
		assert_true(seconds < 5.5, "style %d: the capture stays short (%.1f s)" % [style, seconds])
		if style == CaptureAnimator.Style.KICK:
			assert_true(seen["kick"], "kick: leg out at the moment of contact")
		elif CaptureAnimator.prop_for(style) != PawnToken.Prop.NONE:
			assert_true(seen["prop"], "style %d: prop in hand during the attack" % style)
		else:
			assert_false(seen["prop"], "style %d: nothing in hand" % style)
		assert_false(seen["zoomed"], "style %d: board never zoomed" % style)
		assert_true(victim.position.distance_to(board.base_position(1, 0)) < 1.0, "style %d: opponent landed in base" % style)
		assert_eq(attacker.prop, PawnToken.Prop.NONE, "style %d: prop gone afterwards" % style)
		assert_eq(attacker.arm_raise, 0.0, "style %d: arm back down" % style)
		assert_eq(attacker.costume, PawnToken.Costume.NONE, "style %d: costume off afterwards" % style)
		assert_eq(attacker.modulate.a, 1.0, "style %d: attacker fully shown" % style)
		assert_eq([attacker.arm_aim, attacker.prop_charge], [0.0, 0.0], "style %d: arm and hammer back to normal" % style)
		assert_eq(attacker.kick, 0.0, "style %d: both feet back on the ground" % style)
		assert_eq(attacker.lean, 0.0, "style %d: attacker standing straight" % style)
		assert_eq(attacker.face, PawnToken.Face.NORMAL, "style %d: attacker's face back to normal" % style)
		assert_false(victim.dizzy, "style %d: victim recovered" % style)
		assert_eq(victim.face, PawnToken.Face.NORMAL, "style %d: victim's face back to normal" % style)
		assert_true(victim.visible, "style %d: victim shown" % style)
		assert_eq(victim.modulate.a, 1.0, "style %d: pawn visible again at base" % style)
		assert_eq(victim.rotation, 0.0, "style %d: pawn upright again at base" % style)
		assert_eq(victim.scale, Vector2.ONE, "style %d: pawn at full size at base" % style)
		assert_eq(victim.squash, Vector2.ONE, "style %d: pawn not squashed at base" % style)
		# Effects free themselves shortly after.
		await _wait_seconds(1.0)
	board.queue_free()
	await tree.process_frame


func test_funny_captures_play_their_gag_without_any_splatter() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	tree.root.add_child(board)
	await tree.process_frame
	var attacker := board.pawn_node(0, 0)
	var victim := board.pawn_node(1, 0)
	for style in [CaptureAnimator.Style.SNEEZE, CaptureAnimator.Style.CANNON, CaptureAnimator.Style.TICKLE, CaptureAnimator.Style.ANVIL]:
		_place_on_track(board, attacker, victim)
		var seen := {"splatter": false, "gust": false, "leaves": false, "cannon": false, "hidden": false, "upside_down": false, "laugh": false, "feather": false, "anvil": false, "pancake": false, "inhale": false, "sneeze": false}
		var sample := func() -> void:
			var kinds := _effect_kinds(board)
			if kinds.has(CaptureEffect.Kind.BLOOD_SPLATTER):
				seen["splatter"] = true
			for key in [["gust", CaptureEffect.Kind.GUST], ["leaves", CaptureEffect.Kind.LEAVES], ["cannon", CaptureEffect.Kind.CANNON], ["anvil", CaptureEffect.Kind.ANVIL]]:
				if kinds.has(key[1]):
					seen[key[0]] = true
			if not victim.visible:
				seen["hidden"] = true
			if absf(fposmod(victim.rotation, TAU) - PI) < 0.2:
				seen["upside_down"] = true
			if victim.face == PawnToken.Face.LAUGH:
				seen["laugh"] = true
			if attacker.prop == PawnToken.Prop.FEATHER:
				seen["feather"] = true
			if victim.squash.y < 0.3 and victim.squash.x > 1.6:
				seen["pancake"] = true
			if attacker.face == PawnToken.Face.INHALE:
				seen["inhale"] = true
			if attacker.face == PawnToken.Face.SNEEZE:
				seen["sneeze"] = true
		await _run_capture(board, attacker, victim, style, sample)
		assert_false(seen["splatter"], "style %d: no red splatter" % style)
		match style:
			CaptureAnimator.Style.SNEEZE:
				assert_true(seen["inhale"] and seen["sneeze"], "sneeze: ah... then choo")
				assert_true(seen["gust"], "sneeze: a gust of air")
				assert_true(seen["leaves"], "sneeze: blown away like a leaf")
			CaptureAnimator.Style.CANNON:
				assert_true(seen["cannon"], "cannon: a tiny cannon appears")
				assert_true(seen["hidden"], "cannon: the opponent goes inside")
				assert_true(seen["upside_down"], "cannon: lands head-first")
			CaptureAnimator.Style.TICKLE:
				assert_true(seen["feather"], "tickle: a feather in hand")
				assert_true(seen["laugh"], "tickle: the opponent laughs")
			CaptureAnimator.Style.ANVIL:
				assert_true(seen["anvil"], "anvil: an anvil drops")
				assert_true(seen["pancake"], "anvil: flattened like a pancake")
		assert_true(victim.position.distance_to(board.base_position(1, 0)) < 1.0, "style %d: opponent ends in its base" % style)
		await _wait_seconds(1.0)
	board.queue_free()
	await tree.process_frame


func test_hero_captures_show_their_lightning_beam_and_dive() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	tree.root.add_child(board)
	await tree.process_frame
	var attacker := board.pawn_node(0, 0)
	var victim := board.pawn_node(1, 0)
	var wanted := {
		CaptureAnimator.Style.HAMMER: [CaptureEffect.Kind.STORM, CaptureEffect.Kind.LIGHTNING, CaptureEffect.Kind.ZAP],
		CaptureAnimator.Style.ARMOR: [CaptureEffect.Kind.CHARGE, CaptureEffect.Kind.ENERGY_BEAM],
		CaptureAnimator.Style.SKY_HERO: [CaptureEffect.Kind.TRAIL, CaptureEffect.Kind.SHOCKWAVE],
	}
	for style in wanted:
		_place_on_track(board, attacker, victim)
		var kinds := {}
		var seen := {"charge": 0.0, "lift": 0.0, "costume": PawnToken.Costume.NONE}
		var sample := func() -> void:
			for kind in _effect_kinds(board):
				kinds[kind] = true
			seen["charge"] = maxf(seen["charge"], attacker.prop_charge)
			seen["lift"] = maxf(seen["lift"], attacker.lift)
			if attacker.costume != PawnToken.Costume.NONE:
				seen["costume"] = attacker.costume
		await _run_capture(board, attacker, victim, style, sample)
		for kind in wanted[style]:
			assert_true(kinds.has(kind), "style %d: shows effect %d" % [style, kind])
		assert_false(kinds.has(CaptureEffect.Kind.BLOOD_SPLATTER), "style %d: no red splatter" % style)
		match style:
			CaptureAnimator.Style.HAMMER:
				assert_true(seen["charge"] > 0.9, "the hammer holds the lightning")
			CaptureAnimator.Style.ARMOR:
				assert_eq(seen["costume"], PawnToken.Costume.ARMOR)
				assert_true(seen["lift"] > board.cell_size() * 0.6, "hovers")
			_:
				assert_eq(seen["costume"], PawnToken.Costume.CAPE)
				assert_true(seen["lift"] > board.cell_size() * 3.0, "flies up high")
		await _wait_seconds(1.0)
	board.queue_free()
	await tree.process_frame


func test_capture_on_screen_plays_the_animation() -> void:
	var screen: Node = await _open_ludo(4)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.state.set_pawn_progress(1, 0, 2)
	local_match.state.set_pawn_progress(0, 0, 12)
	(screen.get("board") as BoardView).sync(local_match.state)
	local_match.dice.queue_rolls([3] as Array[int])
	screen.call("_on_dice_pressed")
	await _wait_seconds(9.0)
	assert_eq(screen.get("captures_played"), 1, "one capture animation")
	assert_eq(local_match.state.pawn_progress(1, 0), MatchState.IN_BASE, "victim back in base")
	var board: BoardView = screen.get("board")
	assert_eq(board.pawn_node(0, 0).prop, PawnToken.Prop.NONE, "prop put away after the capture")
	var base_slot := board.grid_to_local(BoardLayout.base_slot_points(1)[0])
	assert_true(board.pawn_node(1, 0).position.distance_to(base_slot) < board.cell_size(), "victim drawn in its base")
	screen.queue_free()
	await tree.process_frame


func test_no_animation_and_no_prop_without_a_capture() -> void:
	var screen: Node = await _open_ludo(4)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.state.set_pawn_progress(0, 0, 12)
	(screen.get("board") as BoardView).sync(local_match.state)
	local_match.dice.queue_rolls([3] as Array[int])
	screen.call("_on_dice_pressed")
	# Check during the walk too: the pawn never holds a prop while walking.
	await _wait_seconds(1.2)
	var board: BoardView = screen.get("board")
	assert_eq(board.pawn_node(0, 0).prop, PawnToken.Prop.NONE, "no prop while walking")
	await _wait_seconds(1.5)
	assert_eq(screen.get("captures_played"), 0, "no capture animation")
	assert_eq(local_match.state.pawn_progress(0, 0), 15)
	screen.queue_free()
	await tree.process_frame


func test_snake_swallows_the_pawn_and_it_pops_out_at_the_tail() -> void:
	var view := SnlBoardView.new()
	view.size = Vector2(600, 660)
	view.setup(SnlBoard.create("t", "T", "", {}, {27: 5}), [0] as Array[int])
	tree.root.add_child(view)
	await tree.process_frame
	var state := SnlState.create([0] as Array[int])
	state.set_position(0, 27)
	view.sync(state)
	var pawn := view.pawn_node(0)
	view.animate_slide(0, 27, 5)
	await _wait_seconds(0.2)
	assert_eq(view.snake_head, 27, "the snake on 27 is animating")
	assert_true(view.snake_mouth > 0.5, "mouth opens wide")
	await _wait_seconds(0.55)
	assert_false(pawn.visible, "pawn swallowed")
	await _wait_seconds(0.5)
	assert_true(view.snake_bulge > 0.0 and view.snake_bulge < 1.0, "bulge travelling down the body")
	await _wait_seconds(1.3)
	assert_true(pawn.visible, "pawn popped out")
	assert_eq(pawn.scale, Vector2.ONE, "back to full size")
	assert_true(pawn.position.distance_to(view.square_center(5)) < view.cell_size(), "at the snake's tail")
	assert_eq(view.snake_head, -1, "snake back to normal")
	assert_eq(view.snake_bulge, -1.0, "no bulge left")
	assert_eq(view.snake_mouth, 0.0, "mouth closed")
	view.queue_free()
	await tree.process_frame


func test_3d_dice_renders_only_when_needed() -> void:
	var dice := Dice3DView.new()
	dice.size = Vector2(128, 128)
	tree.root.add_child(dice)
	await tree.process_frame
	assert_eq(dice._viewport.render_target_update_mode, SubViewport.UPDATE_ONCE, "idle 3D dice renders once")
	await dice.roll_to(4)
	assert_eq(dice._viewport.render_target_update_mode, SubViewport.UPDATE_ONCE, "3D dice returns to on-demand rendering after roll")
	dice.queue_free()
	await tree.process_frame


func test_3d_dice_animates_before_settling_on_the_result() -> void:
	var dice := Dice3DView.new()
	dice.size = Vector2(128, 128)
	tree.root.add_child(dice)
	await tree.process_frame
	var starting_basis := dice._cube.basis
	dice.roll_to(4)
	await tree.create_timer(0.18).timeout
	assert_eq(dice._viewport.render_target_update_mode, SubViewport.UPDATE_ALWAYS, "viewport redraws throughout the roll")
	assert_false(dice._cube.basis.is_equal_approx(starting_basis), "cube visibly rotates before settling")
	await dice._roll_tween.finished
	assert_eq(dice._holder.position.y, 0.0, "bounce settles back onto the board")
	assert_eq(dice.top_face(), 4, "animation settles on the requested result")
	assert_eq(dice._viewport.render_target_update_mode, SubViewport.UPDATE_ONCE, "viewport returns to on-demand rendering")
	dice.queue_free()
	await tree.process_frame


func test_3d_dice_lands_on_the_rolled_value() -> void:
	var dice := Dice3DView.new()
	dice.size = Vector2(128, 128)
	tree.root.add_child(dice)
	await tree.process_frame
	for face in range(1, 7):
		dice.value = face
		assert_eq(dice.top_face(), face, "showing %d puts %d on top" % [face, face])
	for face in [3, 6, 1]:
		await dice.roll_to(face)
		assert_eq(dice.top_face(), face, "rolled %d lands on %d" % [face, face])
		assert_eq(dice.value, face)
	dice.queue_free()
	await tree.process_frame
