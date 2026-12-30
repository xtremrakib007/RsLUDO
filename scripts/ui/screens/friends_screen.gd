extends BaseScreen
## Friends: requests waiting for you, your friends with who is online and a one-tap
## invite, people you played with lately, and the players you blocked.

const STATUS_TEXT := {"online": "Online", "in_room": "In a room", "playing": "Playing", "in_tournament": "In a cup match", "offline": "Offline"}
## Who is online changes often; ask for the list again at most this often.
const REFRESH_MS := 4000

var _list: VBoxContainer
var _next_refresh_ms := 0
var _refresh_wanted := false


func build() -> void:
	add_header("Friends")
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 12)
	content.add_child(_list)
	OnlineService.friends_changed.connect(_render)
	InviteAlerts.changed.connect(_render)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _render())
	OnlineService.presence_changed.connect(func(_count: int, _players: Array) -> void: _refresh_wanted = true)
	OnlineService.connection_changed.connect(func(connected: bool, _detail: String) -> void:
		_refresh_wanted = connected
		_render())
	if OnlineService.is_connected_to_server():
		_refresh_wanted = true
	else:
		OnlineService.ensure_connected()
	_render()


func _process(_delta: float) -> void:
	if not _refresh_wanted or Time.get_ticks_msec() < _next_refresh_ms or not OnlineService.is_connected_to_server():
		return
	_refresh_wanted = false
	_next_refresh_ms = Time.get_ticks_msec() + REFRESH_MS
	OnlineService.request_friends()


## Friends you can play with now first, then by name.
static func sorted_friends(friends: Array) -> Array:
	var order := {"online": 0, "in_room": 1, "playing": 1, "in_tournament": 1}
	var out := friends.filter(func(f: Variant) -> bool: return f is Dictionary)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var oa := int(order.get(str(a.get("status", "")), 2))
		var ob := int(order.get(str(b.get("status", "")), 2))
		if oa != ob:
			return oa < ob
		return str(a.get("display_name", "")).naturalnocasecmp_to(str(b.get("display_name", ""))) < 0)
	return out


func _render() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	var data := OnlineService.friends
	if not OnlineService.is_signed_in():
		_sign_in_card()
	elif not OnlineService.is_connected_to_server():
		_note("Connecting to the online server...")
	elif data.is_empty():
		_note("Loading your friends...")
	else:
		var requests: Array = data.get("requests", [])
		if not requests.is_empty():
			_section("FRIEND REQUESTS")
			for r in requests:
				_request_row(r)
		var friends := sorted_friends(data.get("friends", []))
		if InviteAlerts.should_offer():
			_alerts_card()
		_section("YOUR FRIENDS (%d)" % friends.size())
		if friends.is_empty():
			_note("No friends yet. Add people you played with below, or tap a name in the match chat.")
		for f in friends:
			_friend_row(f)
		var recent: Array = data.get("recent", [])
		if not recent.is_empty():
			_section("PLAYED WITH LATELY")
			for p in recent:
				_recent_row(p)
	var blocked: Array = data.get("blocked", [])
	if not blocked.is_empty():
		_section("BLOCKED")
		for p in blocked:
			var row := _row(str(p.get("display_name", "Player")))
			_row_button(row, "UNBLOCK", UIKit.ButtonKind.SECONDARY, OnlineService.unblock_player.bind(p), 120)


func _sign_in_card() -> void:
	var card := UIKit.card(Palette.PANEL, 20, 18)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(UIKit.label("Sign in to add friends, see who is online and invite them with one tap.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var button := UIKit.button("SIGN IN", UIKit.ButtonKind.PRIMARY, 60)
	button.pressed.connect(SceneRouter.goto.bind("account"))
	box.add_child(button)
	card.add_child(box)
	_list.add_child(card)


## Android app only, once: may friends reach this phone while the game is closed?
func _alerts_card() -> void:
	var card := UIKit.card(Palette.PANEL, 20, 18)
	card.name = "InviteAlertsOffer"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(UIKit.label("Get your friends' invites on your phone, also when RS Ludo is closed? You can turn this off in Settings.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var yes := UIKit.button("GET INVITES", UIKit.ButtonKind.PRIMARY, 56)
	yes.pressed.connect(InviteAlerts.turn_on)
	box.add_child(yes)
	var no := UIKit.button("NO THANKS", UIKit.ButtonKind.GHOST, 48)
	no.pressed.connect(InviteAlerts.not_now)
	box.add_child(no)
	card.add_child(box)
	_list.add_child(card)


func _section(text: String) -> void:
	_list.add_child(UIKit.section_label(text))


func _note(text: String) -> void:
	_list.add_child(UIKit.label(text, 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))


## A card with a name (and a line under it) that buttons can be added to.
func _row(title_text: String, detail: String = "", dot: Color = Color.TRANSPARENT) -> HBoxContainer:
	var card := UIKit.card(Palette.PANEL, 18, 10)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	if dot.a > 0.0:
		row.add_child(UIKit.color_dot(dot, 14))
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	var name_label := UIKit.title(title_text, 19)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	texts.add_child(name_label)
	if not detail.is_empty():
		texts.add_child(UIKit.label(detail, 14, Palette.TEXT_MUTED))
	row.add_child(texts)
	card.add_child(row)
	_list.add_child(card)
	return row


func _row_button(row: HBoxContainer, text: String, kind: int, action: Callable, width: float = 100) -> Button:
	var b := UIKit.button(text, kind, 48)
	b.custom_minimum_size.x = width
	b.pressed.connect(action)
	row.add_child(b)
	return b


func _request_row(r: Dictionary) -> void:
	var row := _row(str(r.get("display_name", "Player")), "wants to be your friend")
	_row_button(row, "ACCEPT", UIKit.ButtonKind.PRIMARY, OnlineService.accept_friend.bind(r))
	_row_button(row, "NO", UIKit.ButtonKind.SECONDARY, OnlineService.decline_friend.bind(r), 64)
	_row_button(row, "MORE", UIKit.ButtonKind.GHOST, _open_sheet.bind(r), 80)


func _friend_row(f: Dictionary) -> void:
	var status := str(f.get("status", "offline"))
	var dot := Color("38d39f") if status == "online" else (Color("6b7694") if status == "offline" else Color("f2b84b"))
	var wins := int(f.get("wins", 0))
	var row := _row(str(f.get("display_name", "Player")), "%s  •  %d win%s" % [STATUS_TEXT.get(status, "Online"), wins, "" if wins == 1 else "s"], dot)
	if status == "online" or (status == "offline" and bool(f.get("on_phone", false))):
		_row_button(row, "INVITE", UIKit.ButtonKind.PRIMARY, _invite.bind(f))
	_row_button(row, "MORE", UIKit.ButtonKind.GHOST, _open_sheet.bind(f), 80)


func _recent_row(p: Dictionary) -> void:
	var row := _row(str(p.get("display_name", "Player")))
	_row_button(row, "ADD", UIKit.ButtonKind.SECONDARY, func() -> void:
		OnlineService.add_friend(p), 80)
	_row_button(row, "MORE", UIKit.ButtonKind.GHOST, _open_sheet.bind(p), 80)


func _open_sheet(p: Dictionary) -> void:
	PlayerSheet.open(self, p)


## Invites a friend to your room, or makes a 2-player room for the two of you first.
func _invite(f: Dictionary) -> void:
	if OnlineService.invite_friend(f):
		SceneRouter.goto("online")
	else:
		show_toast("Leave your current game or search first, then invite.")


func handle_back() -> void:
	SceneRouter.goto("home")
