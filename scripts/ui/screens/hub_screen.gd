class_name HubScreen
extends BaseScreen
## A screen with Home's look: content that fills the height, and the menu bar
## (Rewards, Ranks, Home, Cups, Profile) fixed to the bottom.

## Height of the bottom menu bar before the screen's density scaling.
const NAV_HEIGHT := 118

## The menu bar fixed to the bottom of the screen.
var _nav: PanelContainer


## The bottom menu: Rewards, Ranks, Home, Cups and Profile, all screens the game has.
static func nav_items() -> Array:
	var rewards_count := AppState.claimable_count() + (1 if AppState.can_claim_daily() else 0)
	return [
		{"id": "rewards", "title": "REWARDS", "icon": GameIcon.Kind.GIFT, "badge": LobbyKit.count_text(rewards_count)},
		{"id": "leaderboard", "title": "RANKS", "icon": GameIcon.Kind.PODIUM},
		{"id": "home", "title": "HOME", "icon": GameIcon.Kind.HOME},
		{"id": "tournaments", "title": "CUPS", "icon": GameIcon.Kind.TROPHY},
		{"id": "profile", "title": "PROFILE", "icon": GameIcon.Kind.PERSON},
	]


func add_nav(current_id: String) -> void:
	_nav = LobbyKit.nav_bar(nav_items(), current_id, _on_nav)
	_nav.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_nav.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_nav)
	_finish_nav.call_deferred()


func _on_nav(screen_id: String) -> void:
	SceneRouter.goto(screen_id)


## Scales the menu bar like the rest of the screen once the screen knows its size,
## then keeps the scrolling content clear of it.
func _finish_nav() -> void:
	if not is_instance_valid(_nav):
		return
	_apply_visual_density(_nav)
	_fit_layout()


func _bottom_reserve() -> int:
	return int(NAV_HEIGHT * _screen_density) if is_instance_valid(_nav) and _nav.visible else 0


func _fills_screen() -> bool:
	return true


func _fit_layout() -> void:
	super._fit_layout()
	if is_instance_valid(_nav) and size.x > 0.0:
		# On wide screens the menu's buttons stay within the content column.
		var side := maxf(6.0, (size.x - _max_content_width()) * 0.5)
		var style := _nav.get_theme_stylebox("panel")
		style.content_margin_left = side
		style.content_margin_right = side
