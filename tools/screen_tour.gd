extends Node
## Renders every menu screen to PNG files so the whole app's look can be reviewed at once.
##   xvfb-run godot --path . --resolution 720x1600 res://tools/screen_tour.tscn
## Images go to the folder in SCREENSHOT_DIR (default user://screen_tour).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _ready() -> void:
	await get_tree().process_frame
	SceneRouter.navigation_enabled = false
	var out_dir := OS.get_environment("SCREENSHOT_DIR")
	if out_dir.is_empty():
		out_dir = OS.get_user_data_dir().path_join("screen_tour")
	DirAccess.make_dir_recursive_absolute(out_dir)
	AppState.guest_name = "Guest 0427"
	for id in ["splash", "welcome", "home", "online", "account", "tournaments", "about", "profile", "settings", "rules", "history", "rewards", "events"]:
		await _shot(id, out_dir)
	AppState.pending_mode_id = ClassicMode.ID
	await _shot("player_select", out_dir, "player_select_classic")
	AppState.pending_mode_id = SnakesLaddersMode.ID
	await _shot("player_select", out_dir, "player_select_snake")
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, 4)
	await _shot("board_select", out_dir)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	await _shot("lobby", out_dir)
	await _shot("game", out_dir)
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, 4)
	AppState.match_config.board_id = "classic"
	await _shot("snl_game", out_dir)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	AppState.last_ranking = [2, 0] as Array[int]
	await _shot("result", out_dir)
	get_tree().quit()


func _shot(screen_id: String, out_dir: String, file_name: String = "") -> void:
	var packed: PackedScene = load(SceneRouterScript.SCREENS[screen_id])
	var screen := packed.instantiate()
	get_tree().root.add_child(screen)
	for i in 70:
		await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	var path := out_dir.path_join(OS.get_environment("SCREENSHOT_PREFIX") + (file_name if not file_name.is_empty() else screen_id) + ".png")
	image.save_png(path)
	print("saved ", path)
	screen.queue_free()
	await get_tree().process_frame
