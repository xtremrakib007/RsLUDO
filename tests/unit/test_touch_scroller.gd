extends "res://tests/test_case.gd"
## Phone-style scrolling: a drag that starts on a button scrolls the page and does
## not press the button; a tap still presses it.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _open_rewards() -> Node:
	var screen: Node = load(SceneRouterScript.SCREENS["rewards"]).instantiate()
	tree.root.add_child(screen)
	for i in 3:
		await tree.process_frame
	var scroller: TouchScroller = screen.get("_touch_scroller")
	scroller.force_enabled = true
	return screen


## A visible button on the page, in the middle of the screen.
func _middle_button(screen: Node) -> Button:
	var scroll: ScrollContainer = screen.get("_scroll")
	var view := scroll.get_global_rect()
	for node in (screen.get("content") as Node).find_children("*", "Button", true, false):
		var b := node as Button
		var r := b.get_global_rect()
		if b.is_visible_in_tree() and r.position.y > view.position.y + 40.0 and r.end.y < view.end.y - 40.0:
			return b
	return null


func _press(at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	tree.root.push_input(e, true)


func _move(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT
	tree.root.push_input(e, true)


func test_drag_on_a_button_scrolls_without_pressing_it() -> void:
	var screen: Node = await _open_rewards()
	var scroll: ScrollContainer = screen.get("_scroll")
	var bar := scroll.get_v_scroll_bar()
	assert_true(bar.max_value - bar.page > 50.0, "the rewards page is taller than the screen")
	var button := _middle_button(screen)
	assert_not_null(button, "a button to start the drag on")
	var presses := [0]
	button.pressed.connect(func() -> void: presses[0] += 1)
	var at := button.get_global_rect().get_center()
	_press(at, true)
	await tree.process_frame
	for i in 10:
		at.y -= 24.0
		_move(at)
		await tree.process_frame
	_press(at, false)
	for i in 5:
		await tree.process_frame
	assert_true(bar.value > 100.0, "the page followed the finger (scrolled %d)" % int(bar.value))
	assert_eq(presses[0], 0, "the button under the finger was not pressed")
	screen.queue_free()
	await tree.process_frame


func test_tap_on_a_button_still_presses_it() -> void:
	var screen: Node = await _open_rewards()
	var button := _middle_button(screen)
	assert_not_null(button, "a button to tap")
	var presses := [0]
	button.pressed.connect(func() -> void: presses[0] += 1)
	var at := button.get_global_rect().get_center()
	_press(at, true)
	await tree.process_frame
	_move(at + Vector2(0, -4))
	await tree.process_frame
	_press(at + Vector2(0, -4), false)
	await tree.process_frame
	assert_eq(presses[0], 1, "a small wobble is still a tap")
	assert_eq(int((screen.get("_scroll") as ScrollContainer).get_v_scroll_bar().value), 0, "a tap does not scroll")
	screen.queue_free()
	await tree.process_frame


func test_glide_slows_to_a_stop() -> void:
	var screen: Node = await _open_rewards()
	var scroll: ScrollContainer = screen.get("_scroll")
	var bar := scroll.get_v_scroll_bar()
	var scroller: TouchScroller = screen.get("_touch_scroller")
	var at := scroll.get_global_rect().get_center()
	_press(at, true)
	await tree.process_frame
	for i in 3:
		at.y -= 30.0
		_move(at)
		await tree.process_frame
	_press(at, false)
	var after_release := bar.value
	for i in 4:
		await tree.process_frame
	assert_true(bar.value > after_release, "the page keeps gliding after the finger lifts")
	await tree.create_timer(3.0).timeout
	assert_false(scroller.is_moving(), "the glide stops on its own")
	screen.queue_free()
	await tree.process_frame
