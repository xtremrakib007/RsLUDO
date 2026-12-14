extends BaseScreen
## Online account: sign in or create an account with email and password, then
## view stats, change name or password, and sign out. Guests keep playing without one.

var _status: Label
var _signed_out_box: VBoxContainer
var _signed_in_box: VBoxContainer
var _email: LineEdit
var _password: LineEdit
var _display_name: LineEdit
var _profile_label: Label
var _stats_label: Label
var _new_name: LineEdit
var _old_password: LineEdit
var _new_password: LineEdit
var _history_box: VBoxContainer
var _busy := false


func build() -> void:
	add_header("Online Account")
	_status = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	content.add_child(_build_signed_out())
	content.add_child(_build_signed_in())
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh())
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	if not OnlineService.is_connected_to_server():
		if OnlineService.ensure_connected(AppState.guest_name):
			_status.text = "Connecting to the online server..."
		else:
			_status.text = "Set the server address on the Online screen first."
	else:
		OnlineService.request_account()
	_refresh()


func _edit(placeholder: String, secret: bool = false) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.secret = secret
	edit.custom_minimum_size.y = 56
	edit.select_all_on_focus = true
	return edit


func _build_signed_out() -> Control:
	_signed_out_box = VBoxContainer.new()
	_signed_out_box.add_theme_constant_override("separation", 10)
	var card := UIKit.card(Palette.PANEL, 20, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(UIKit.label("EMAIL", 13, Palette.TEXT_MUTED))
	_email = _edit("you@example.com")
	_email.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	box.add_child(_email)
	box.add_child(UIKit.label("PASSWORD", 13, Palette.TEXT_MUTED))
	_password = _edit("At least 8 characters", true)
	_password.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PASSWORD
	_password.text_submitted.connect(func(_text: String) -> void: _sign_in())
	box.add_child(_password)
	box.add_child(UIKit.label("DISPLAY NAME (new accounts)", 13, Palette.TEXT_MUTED))
	_display_name = _edit("Name other players see")
	_display_name.max_length = 18
	_display_name.text = AppState.guest_name if AppState.has_profile() else ""
	box.add_child(_display_name)
	var sign_in := UIKit.button("SIGN IN", UIKit.ButtonKind.PRIMARY, 60)
	sign_in.pressed.connect(_sign_in)
	box.add_child(sign_in)
	var create := UIKit.button("CREATE ACCOUNT", UIKit.ButtonKind.SECONDARY, 58)
	create.pressed.connect(_create_account)
	box.add_child(create)
	card.add_child(box)
	_signed_out_box.add_child(card)
	_signed_out_box.add_child(UIKit.label("An account keeps your wins, match history and tournament results across devices, and is needed to enter tournaments. Your guest games so far are added to a new account.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	_signed_out_box.add_child(UIKit.label("Google, Facebook, Microsoft and phone sign-in need provider setup on the server and are not available yet.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	var guest := UIKit.button("Keep playing as guest", UIKit.ButtonKind.GHOST, 52)
	guest.pressed.connect(SceneRouter.goto.bind("online"))
	_signed_out_box.add_child(guest)
	return _signed_out_box


func _build_signed_in() -> Control:
	_signed_in_box = VBoxContainer.new()
	_signed_in_box.add_theme_constant_override("separation", 10)
	var hero := UIKit.card(Color("10214c"), 22, 16)
	var hero_box := VBoxContainer.new()
	hero_box.add_theme_constant_override("separation", 4)
	_profile_label = UIKit.title("", 26, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	hero_box.add_child(_profile_label)
	_stats_label = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	hero_box.add_child(_stats_label)
	hero.add_child(hero_box)
	_signed_in_box.add_child(hero)

	var name_card := UIKit.card(Palette.PANEL, 18, 12)
	var name_box := VBoxContainer.new()
	name_box.add_theme_constant_override("separation", 8)
	name_box.add_child(UIKit.label("DISPLAY NAME", 13, Palette.TEXT_MUTED))
	_new_name = _edit("Name other players see")
	_new_name.max_length = 18
	name_box.add_child(_new_name)
	var save_name := UIKit.button("SAVE NAME", UIKit.ButtonKind.SECONDARY, 54)
	save_name.pressed.connect(_save_name)
	name_box.add_child(save_name)
	name_card.add_child(name_box)
	_signed_in_box.add_child(name_card)

	var history_card := UIKit.card(Palette.PANEL, 18, 12)
	var history := VBoxContainer.new()
	history.add_theme_constant_override("separation", 6)
	history.add_child(UIKit.label("RECENT ONLINE MATCHES", 13, Palette.TEXT_MUTED))
	_history_box = VBoxContainer.new()
	history.add_child(_history_box)
	history_card.add_child(history)
	_signed_in_box.add_child(history_card)

	var password_card := UIKit.card(Palette.PANEL, 18, 12)
	var password_box := VBoxContainer.new()
	password_box.add_theme_constant_override("separation", 8)
	password_box.add_child(UIKit.label("CHANGE PASSWORD", 13, Palette.TEXT_MUTED))
	_old_password = _edit("Current password", true)
	password_box.add_child(_old_password)
	_new_password = _edit("New password (8+ characters)", true)
	password_box.add_child(_new_password)
	var change := UIKit.button("UPDATE PASSWORD", UIKit.ButtonKind.SECONDARY, 54)
	change.pressed.connect(_change_password)
	password_box.add_child(change)
	password_box.add_child(UIKit.label("Changing your password signs out your other devices.", 13, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	password_card.add_child(password_box)
	_signed_in_box.add_child(password_card)

	var sign_out := UIKit.button("SIGN OUT", UIKit.ButtonKind.GHOST, 56)
	sign_out.pressed.connect(_sign_out)
	_signed_in_box.add_child(sign_out)
	return _signed_in_box


func _refresh() -> void:
	var signed_in := OnlineService.is_signed_in()
	_signed_in_box.visible = signed_in
	_signed_out_box.visible = not signed_in
	if signed_in:
		var account := OnlineService.account
		var stats: Dictionary = account.get("stats", {})
		_profile_label.text = str(account.get("display_name", ""))
		_stats_label.text = "%s\nWins %d  •  Games %d  •  Tournaments %d  •  Cups won %d" % [str(account.get("email", "")), int(stats.get("wins", 0)), int(stats.get("games_played", 0)), int(stats.get("tournaments_played", 0)), int(stats.get("tournament_wins", 0))]
		if _new_name.text.is_empty():
			_new_name.text = str(account.get("display_name", ""))
		if OnlineService.is_connected_to_server():
			OnlineService.request_history()


func _require_connection() -> bool:
	if OnlineService.is_connected_to_server():
		return true
	_status.text = "Not connected. Open the Online screen and connect to the server first."
	return false


func _validate_credentials() -> bool:
	var email := _email.text.strip_edges()
	if not email.contains("@") or not email.contains("."):
		_status.text = "Enter a valid email address."
		return false
	if _password.text.length() < 8:
		_status.text = "Password must be at least 8 characters."
		return false
	return true


func _sign_in() -> void:
	if _busy or not _require_connection() or not _validate_credentials():
		return
	_busy = true
	_status.text = "Signing in..."
	OnlineService.sign_in(_email.text, _password.text)


func _create_account() -> void:
	if _busy or not _require_connection() or not _validate_credentials():
		return
	var name := _display_name.text.strip_edges()
	if name.is_empty():
		_status.text = "Choose a display name for your account."
		return
	_busy = true
	_status.text = "Creating your account..."
	OnlineService.register_account(_email.text, _password.text, name)


func _save_name() -> void:
	var name := _new_name.text.strip_edges()
	if name.is_empty():
		_status.text = "Enter a display name."
		return
	if _require_connection():
		OnlineService.update_display_name(name)


func _change_password() -> void:
	if _new_password.text.length() < 8:
		_status.text = "New password must be at least 8 characters."
		return
	if _require_connection():
		_status.text = "Updating password..."
		OnlineService.change_password(_old_password.text, _new_password.text)


func _sign_out() -> void:
	if _require_connection():
		OnlineService.sign_out()


func _on_connection_changed(connected: bool, detail: String) -> void:
	_status.text = detail
	if connected:
		_refresh()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"ERROR":
			_busy = false
			_status.text = OnlineService.error_text(message)
		"AUTH_OK":
			_busy = false
			_password.text = ""
			_old_password.text = ""
			_new_password.text = ""
			_new_name.text = ""
			_status.text = "Signed in. Your progress is saved to your account."
			_refresh()
		"LOGGED_OUT":
			_status.text = "Signed out. You can keep playing as a guest."
		"PROFILE_UPDATED":
			_status.text = "Display name saved."
		"MY_HISTORY":
			_render_history(message.get("matches", []))


func _render_history(rows: Array) -> void:
	for child in _history_box.get_children():
		child.queue_free()
	if rows.is_empty():
		_history_box.add_child(UIKit.label("No online matches yet.", 15, Palette.TEXT_MUTED))
		return
	for row in rows.slice(0, 10):
		var names: Array[String] = []
		for p in row.get("players", []):
			names.append(str(p.get("display_name", "?")))
		var outcome := "Won" if bool(row.get("won", false)) else "Place %d" % int(row.get("place", 0))
		var kind := "Tournament" if row.get("tournament_id") != null else "Match"
		var line := "%s  •  %s  •  %s" % [outcome, kind, " vs ".join(names)]
		_history_box.add_child(UIKit.label(line, 15, Palette.ACCENT if bool(row.get("won", false)) else Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))


func handle_back() -> void:
	SceneRouter.goto("online")
