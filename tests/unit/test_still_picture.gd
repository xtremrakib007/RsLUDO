extends "res://tests/test_case.gd"
## The board and background are drawn once into a texture (scripts/ui/still_picture.gd).


func test_the_board_is_drawn_apart_from_its_pawns() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	board.setup([0, 2] as Array[int])
	tree.root.add_child(board)
	await tree.process_frame
	var picture: StillPicture = board.get("_picture")
	assert_not_null(picture, "the board has its own picture")
	assert_eq(picture.get_index(), 0, "the pawns stand on top of the board")
	assert_eq(picture.size, board.size, "the picture covers the board")
	assert_eq(picture.margin, 40.0, "with room for the frame and shadow")
	assert_false(board.has_method("_draw"), "moving a pawn does not draw the board again")
	var before: int = picture.get("_turn")
	board.set_view_turns(1)
	assert_eq(int(picture.get("_turn")), before + 1, "turning the board draws it again")
	board.queue_free()
	await tree.process_frame


func test_without_a_screen_the_shapes_are_drawn_directly() -> void:
	var painted: Array[Control] = []
	var picture := StillPicture.new(func(canvas: Control) -> void: painted.append(canvas))
	picture.size = Vector2(100, 50)
	tree.root.add_child(picture)
	for i in 6:
		await tree.process_frame
	if DisplayServer.get_name() == "headless":
		assert_false(picture.is_still(), "no texture without a screen")
	assert_true(painted.has(picture) or picture.is_still(), "the picture is never missing")
	picture.queue_free()
	await tree.process_frame


func test_standing_pawns_share_one_picture_per_colour() -> void:
	var board := BoardView.for_count(6)
	board.size = Vector2(600, 700)
	board.looks = {1: "robot"}
	board.setup([0, 1, 2, 3, 4, 5] as Array[int])
	tree.root.add_child(board)
	await tree.process_frame
	var pictures: PawnPictures = board.get("_pawn_pictures")
	assert_eq((pictures.get("_looks") as Dictionary).size(), 6, "one picture for each colour")
	assert_eq(str(pictures.get("_looks")[1]), "robot", "with the token that player chose")
	assert_true(board.pawn_node(3, 2).pictures == pictures, "every pawn uses them")
	if DisplayServer.get_name() == "headless":
		assert_false(pictures.has(0, "classic"), "without a screen the shapes are drawn")
	board.queue_free()
	await tree.process_frame


func test_only_a_pawn_standing_normally_is_shown_as_a_picture() -> void:
	var pawn := PawnToken.new()
	assert_true(pawn.is_resting(), "standing")
	pawn.highlighted = true
	pawn.lift = 5.0
	pawn.facing = -1.0
	assert_true(pawn.is_resting(), "bouncing on the spot only moves the picture")
	pawn.set_hop(0.5)
	assert_false(pawn.is_resting(), "walking moves arms and legs")
	pawn.set_hop(1.0)
	for change in [["arm_raise", 0.5], ["kick", 0.5], ["prop", PawnToken.Prop.SWORD], ["dizzy", true], ["knocked_out", true], ["climb_t", 0.3], ["face", PawnToken.Face.LAUGH]]:
		var before: Variant = pawn.get(change[0])
		pawn.set(change[0], change[1])
		assert_false(pawn.is_resting(), "%s is drawn live" % change[0])
		pawn.set(change[0], before)
	assert_true(pawn.is_resting(), "standing again")
	pawn.free()
