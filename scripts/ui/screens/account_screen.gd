extends BaseScreen
## Online account: continue with Google (or other options enabled in Firebase)
## or use email and password, then view
## stats, link sign-in methods, change name or password, and sign out.
## Guests keep playing without an account.

var _status: Label
var _signed_out_box: VBoxContainer
var _signed_in_box: VBoxContainer
var _email: LineEdit
var _password: LineEdit
var _profile_label: Label
var _stats_label: Label
var _new_name: LineEdit
var _old_password: LineEdit
var _new_password: LineEdit
var _history_box: VBoxContainer
var _social_button: Button
var _social_note: Label
var _social_pending: Control
var _providers_label: Label
var _link_social_button: Button
var _password_title: Label
var _password_card: Control
var _delete_open: Button
var _delete_card: Control
var _delete_note: Label
var _delete_password: LineEdit
var _delete_confirm: Button
var _busy := false


func build() -> void:
	add_header("Online Account")
	_status = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)
	content.add_child(_build_social_pending())
	content.add_child(_build_signed_out())
	content.add_child(_build_signed_in())
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh())
	OnlineService.message_received.connect(_on_message)
	OnlineService.connection_changed.connect(_on_connection_changed)
	OnlineService.social_sign_in_changed.connect(_on_social_changed)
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
	_signed_out_box.add_child(UIKit.title("Sign in or sign up to play online", 22, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	_social_button = UIKit.button("CONTINUE WITH GOOGLE", UIKit.ButtonKind.PRIMARY, 62)
	UIKit.style_button(_social_button, Color.WHITE, Color("1f1f1f"), 2, 22, Color("dadce0"))
	_social_button.pressed.connect(_start_social.bind(false))
	_signed_out_box.add_child(_social_button)
	_social_note = UIKit.label("", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	_signed_out_box.add_child(_social_note)
	_signed_out_box.add_child(UIKit.label("or use email", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER))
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
	_password.text_submitted.connect(func(_text: String) -> void: _continue_with_email())
	box.add_child(_password)
	var go := UIKit.button("CONTINUE WITH EMAIL", UIKit.ButtonKind.PRIMARY, 60)
	go.pressed.connect(_continue_with_email)
	box.add_child(go)
	box.add_child(UIKit.label("New here? This creates your account in the same step, with your current player name. You can change the name later.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	card.add_child(box)
	_signed_out_box.add_child(card)
	_signed_out_box.add_child(UIKit.label("An account keeps your wins, match history and tournament results across devices, and is needed to enter tournaments. Your guest games so far are added to a new account.", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	if not UIKit.privacy_url().is_empty():
		var privacy := UIKit.button("Privacy policy", UIKit.ButtonKind.GHOST, 48)
		privacy.pressed.connect(func() -> void: OS.shell_open(UIKit.privacy_url()))
		_signed_out_box.add_child(privacy)
	var guest := UIKit.button("Keep playing as guest", UIKit.ButtonKind.GHOST, 52)
	guest.pressed.connect(_play_as_guest)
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
	var play := UIKit.button("PLAY ONLINE", UIKit.ButtonKind.PRIMARY, 60)
	play.pressed.connect(SceneRouter.goto.bind("online"))
	_signed_in_box.add_child(play)

	var methods := UIKit.card(Palette.PANEL, 18, 12)
	var methods_box := VBoxContainer.new()
	methods_box.add_theme_constant_override("separation", 8)
	methods_box.add_child(UIKit.label("SIGN-IN METHODS", 13, Palette.TEXT_MUTED))
	_providers_label = UIKit.label("", 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true)
	methods_box.add_child(_providers_label)
	_link_social_button = UIKit.button("LINK GOOGLE", UIKit.ButtonKind.SECONDARY, 54)
	_link_social_button.pressed.connect(_toggle_social_link)
	methods_box.add_child(_link_social_button)
	methods.add_child(methods_box)
	_signed_in_box.add_child(methods)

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
	_password_title = UIKit.label("CHANGE PASSWORD", 13, Palette.TEXT_MUTED)
	password_box.add_child(_password_title)
	_old_password = _edit("Current password", true)
	password_box.add_child(_old_password)
	_new_password = _edit("New password (8+ characters)", true)
	password_box.add_child(_new_password)
	var change := UIKit.button("UPDATE PASSWORD", UIKit.ButtonKind.SECONDARY, 54)
	change.pressed.connect(_change_password)
	password_box.add_child(change)
	password_box.add_child(UIKit.label("Changing your password signs out your other devices.", 13, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	password_card.add_child(password_box)
	_password_card = password_card
	_signed_in_box.add_child(password_card)

	var sign_out := UIKit.button("SIGN OUT", UIKit.ButtonKind.GHOST, 56)
	sign_out.pressed.connect(_sign_out)
	_signed_in_box.add_child(sign_out)
	_signed_in_box.add_child(_build_delete())
	return _signed_in_box


## Deleting the account: a quiet button that opens a card explaining what goes, then confirms.
func _build_delete() -> Control:
	var box := VBoxContainer.new()
	_delete_open = UIKit.button("DELETE ACCOUNT", UIKit.ButtonKind.GHOST, 52)
	_delete_open.name = "DeleteAccount"
	_delete_open.pressed.connect(_show_delete.bind(true))
	box.add_child(_delete_open)
	_delete_card = UIKit.card(Color("4a1f33"), 18, 14)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 10)
	inner.add_child(UIKit.title("Delete your account?", 22))
	inner.add_child(UIKit.label("This cannot be undone. Your email, sign-in, online stats, coins won online, cup entries and messages, and your saved game on our server are deleted. Other players keep their matches with you, shown as \"Deleted player\". Progress saved on this device stays on it.", 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_LEFT, true))
	_delete_note = UIKit.label("", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	inner.add_child(_delete_note)
	_delete_password = _edit("Your password", true)
	inner.add_child(_delete_password)
	_delete_confirm = UIKit.button("DELETE FOREVER", UIKit.ButtonKind.SECONDARY, 56)
	UIKit.style_button(_delete_confirm, Color("c8323f"), Color.WHITE, 2, 22, Color("ff9b9b"))
	_delete_confirm.pressed.connect(_delete_account)
	inner.add_child(_delete_confirm)
	var keep := UIKit.button("KEEP MY ACCOUNT", UIKit.ButtonKind.GHOST, 52)
	keep.pressed.connect(_show_delete.bind(false))
	inner.add_child(keep)
	_delete_card.add_child(inner)
	_delete_card.visible = false
	box.add_child(_delete_card)
	return box


func _show_delete(open: bool) -> void:
	_delete_password.text = ""
	_delete_open.visible = not open
	_delete_card.visible = open
	var providers: Dictionary = OnlineService.account.get("providers", {})
	var linked := bool(providers.get("linked", false)) and OnlineService.has_social_sign_in()
	var social: Array = providers.get("social", []) if providers.get("social") is Array else []
	_delete_password.visible = not linked
	_delete_note.text = ("To confirm, sign in with %s once more on the next page." % providers_phrase(social)) if linked else "To confirm, enter your password."
	_delete_confirm.text = "CONTINUE TO DELETE" if linked else "DELETE FOREVER"
	_delete_confirm.set_meta("social", linked)


func _delete_account() -> void:
	if not _require_connection():
		return
	if bool(_delete_confirm.get_meta("social", false)):
		_status.text = "Opening sign-in..."
		OnlineService.delete_account_with_social()
		return
	if _delete_password.text.is_empty():
		show_toast("Enter your password to delete the account.")
		return
	_status.text = "Deleting your account..."
	OnlineService.delete_account(_delete_password.text)


func _build_social_pending() -> Control:
	var card := UIKit.card(Color("3b2a6b"), 20, 14)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(UIKit.label("Finish signing in in your browser, then come back here. This page updates by itself.", 17, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var reopen := UIKit.button("OPEN SIGN-IN PAGE", UIKit.ButtonKind.SECONDARY, 52)
	reopen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reopen.pressed.connect(OnlineService.open_sign_in_page)
	row.add_child(reopen)
	var cancel := UIKit.button("CANCEL", UIKit.ButtonKind.GHOST, 52)
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(OnlineService.cancel_social_sign_in)
	row.add_child(cancel)
	box.add_child(row)
	card.add_child(box)
	_social_pending = card
	return card


const PROVIDER_NAMES := {"google": "Google", "facebook": "Facebook", "microsoft": "Microsoft", "phone": "Phone", "email": "Email"}


## "Google", "Google or Facebook", "Google, Facebook or Phone".
static func providers_phrase(providers: Array) -> String:
	var names: Array[String] = []
	for p in providers:
		names.append(PROVIDER_NAMES.get(str(p), str(p).capitalize()))
	if names.is_empty():
		return "Google"
	if names.size() == 1:
		return names[0]
	return ", ".join(names.slice(0, names.size() - 1)) + " or " + names[-1]


func _start_social(link: bool) -> void:
	if not _require_connection():
		return
	if not OnlineService.has_social_sign_in():
		_status.text = "Google sign-in is not set up on this server yet."
		return
	_status.text = "Opening sign-in..."
	OnlineService.social_sign_in(link)


func _toggle_social_link() -> void:
	if not _require_connection():
		return
	var providers: Dictionary = OnlineService.account.get("providers", {})
	if bool(providers.get("linked", false)):
		OnlineService.unlink_social()
	else:
		_start_social(true)


func _on_social_changed(status: String) -> void:
	_social_pending.visible = status == "browser"
	match status:
		"browser":
			_status.text = "Waiting for sign-in..."
		"failed":
			if _status.text == "Waiting for sign-in..." or _status.text == "Opening sign-in...":
				_status.text = "Sign-in was not completed."
	_refresh()


func _refresh() -> void:
	_social_pending.visible = OnlineService.is_social_sign_in_pending()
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
		var providers: Dictionary = account.get("providers", {})
		var has_password := bool(providers.get("password", true))
		var linked := bool(providers.get("linked", false))
		var social: Array = providers.get("social", []) if providers.get("social") is Array else []
		var names: Array[String] = []
		if has_password:
			names.append("Email and password")
		for p in social:
			names.append(PROVIDER_NAMES.get(str(p), str(p).capitalize()))
		_providers_label.text = ", ".join(names) if not names.is_empty() else "None"
		_link_social_button.text = ("UNLINK " + providers_phrase(social).to_upper()) if linked else ("LINK " + providers_phrase(OnlineService.social_providers).to_upper())
		_link_social_button.visible = linked or OnlineService.has_social_sign_in()
		# Accounts without an email (phone sign-in) cannot use a password.
		_password_card.visible = account.get("email") != null
		_password_title.text = "CHANGE PASSWORD" if has_password else "SET A PASSWORD (to also sign in with email)"
		_old_password.visible = has_password
		if OnlineService.is_connected_to_server():
			OnlineService.request_history()
	else:
		var available := OnlineService.has_social_sign_in()
		_social_button.disabled = not available
		_social_button.text = "CONTINUE WITH " + providers_phrase(OnlineService.social_providers).to_upper()
		_social_note.text = "" if available else ("Google sign-in is not set up on this server yet." if OnlineService.is_connected_to_server() else "")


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


## Signs in, or creates the account when the email is new, in one step.
func _continue_with_email() -> void:
	if _busy or not _require_connection() or not _validate_credentials():
		return
	_busy = true
	_status.text = "Signing in..."
	OnlineService.continue_with_email(_email.text, _password.text)


func _save_name() -> void:
	var name := _new_name.text.strip_edges()
	if name.is_empty():
		_status.text = "Enter a display name."
		return
	if _require_connection():
		OnlineService.update_display_name(name)


func _change_password() -> void:
	var has_password := bool((OnlineService.account.get("providers", {}) as Dictionary).get("password", true))
	if has_password and _old_password.text.is_empty():
		_status.text = "Enter your current password."
		return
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
			# The delete button is at the bottom of the page, far from the status line.
			if _delete_card.visible:
				show_toast(_status.text)
		"AUTH_OK":
			_busy = false
			_password.text = ""
			_old_password.text = ""
			_new_password.text = ""
			_new_name.text = ""
			_status.text = "Account created. Your progress is saved to it." if bool(message.get("new_account", false)) else "Signed in. Your progress is saved to your account."
			_refresh()
		"LOGGED_OUT":
			_status.text = "Signed out. You can keep playing as a guest."
		"ACCOUNT_DELETED":
			_show_delete(false)
			_new_name.text = ""
			_refresh()
			_status.text = "Your account was deleted. You can keep playing as a guest."
			show_toast(_status.text)
		"PROFILE_UPDATED":
			_status.text = "Display name saved."
		"SOCIAL_LINKED":
			_status.text = "Google is now linked. You can sign in with Google on any device."
			_refresh()
		"ACCOUNT":
			_refresh()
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


func _play_as_guest() -> void:
	OnlineService.guest_chosen = true
	SceneRouter.goto("online")


func handle_back() -> void:
	# Signed-out players reach this page from the Online button; going back
	# to the online screen would only bring them here again.
	if OnlineService.is_signed_in() or OnlineService.guest_chosen:
		SceneRouter.goto("online")
	else:
		SceneRouter.goto("home")
