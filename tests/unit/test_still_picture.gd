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
