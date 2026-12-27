extends BaseScreen
## Events: this week's challenge (a new one every Monday) and the online cups.

var _event_box: VBoxContainer


func build() -> void:
	add_header("Events")
	content.add_child(UIKit.section_label("THIS WEEK'S CHALLENGE"))
	_event_box = VBoxContainer.new()
	content.add_child(_event_box)
	_build_event()

	content.add_child(UIKit.section_label("COMING UP"))
	var day := Rewards.today()
	var upcoming := UIKit.card(Palette.PANEL, 20, 14)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	for i in range(1, 4):
		var next := Rewards.event_for_week(Rewards.week_of(day) + i)
		var label := "Next week" if i == 1 else "In %d weeks" % i
		list.add_child(UIKit.label("%s: %s - %s (+%d coins)" % [label, next.title, next.text, next.coins], 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	upcoming.add_child(list)
	content.add_child(upcoming)

	content.add_child(UIKit.section_label("ONLINE CUPS"))
	var cups := UIKit.card(Color("4a3510"), 20, 16)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	heading.add_child(GameIcon.new(GameIcon.Kind.TROPHY, 30))
	heading.add_child(UIKit.title("Free Quick Cups", 22, Color("ffe17a")))
	column.add_child(heading)
	column.add_child(UIKit.label("Knockout tournaments against real players. A new cup opens as soon as one fills up. Sign in to enter.", 16, Color("f5e6c4"), HORIZONTAL_ALIGNMENT_LEFT, true))
	var open := UIKit.button("OPEN TOURNAMENTS", UIKit.ButtonKind.PRIMARY, 56)
	open.pressed.connect(SceneRouter.goto.bind("tournaments"))
	column.add_child(open)
	cups.add_child(column)
	content.add_child(cups)


func _build_event() -> void:
	for child in _event_box.get_children():
		_event_box.remove_child(child)
		child.queue_free()
	var info := AppState.current_event()
	var event: Dictionary = info.event
	var progress := mini(int(info.progress), int(event.target))
	var card := UIKit.card(Color("173b79"), 22, 18)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.add_child(UIKit.title(str(event.title), 28, Color("ffe17a")))
	column.add_child(UIKit.label(str(event.text), 19, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, true))
	var bar := ProgressBar.new()
	bar.max_value = float(event.target)
	bar.value = float(progress)
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 16)
	column.add_child(bar)
	var days := int(info.days_left)
	column.add_child(UIKit.label("%d / %d  •  %s left  •  Reward: %d coins" % [progress, event.target, "1 day" if days == 1 else "%d days" % days, event.coins], 15, Color("d8eaff"), HORIZONTAL_ALIGNMENT_LEFT, true))
	var claim: Button
	if info.claimed:
		claim = UIKit.button("REWARD CLAIMED", UIKit.ButtonKind.GHOST, 56)
		claim.disabled = true
	elif AppState.can_claim_event():
		claim = UIKit.button("CLAIM %d COINS" % event.coins, UIKit.ButtonKind.PRIMARY, 56)
		claim.pressed.connect(_claim)
	else:
		claim = UIKit.button("PLAY NOW", UIKit.ButtonKind.SECONDARY, 56)
		claim.pressed.connect(_play_for.bind(str(event.stat)))
	column.add_child(claim)
	card.add_child(column)
	_event_box.add_child(card)
	if is_node_ready():
		_apply_visual_density(_event_box)


func _claim() -> void:
	var amount := AppState.claim_event()
	if amount > 0:
		AudioManager.play_win()
		show_toast("+%d coins! See you next week." % amount)
	_build_event()


## Opens the game the challenge needs.
func _play_for(stat: String) -> void:
	if stat.ends_with("online"):
		SceneRouter.goto("online")
		return
	var snake := stat.ends_with(SnakesLaddersMode.ID)
	AppState.pending_play = {"kind": PlayChoices.OFFLINE, "count": 4, "variation": PlayChoices.SNAKE if snake else PlayChoices.CLASSIC, "team": stat.ends_with("team")}
	SceneRouter.goto("play")


func handle_back() -> void:
	SceneRouter.goto("home")
