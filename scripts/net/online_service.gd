extends Node
## WebSocket client for the RsLUDO online server: connection, sign-in, presence,
## rooms, matches and tournaments. Screens call the request functions and listen
## to the signals; the server is authoritative for everything.

signal connection_changed(connected: bool, detail: String)
## The same for the match being played, which may have a connection of its own.
signal match_connection_changed(connected: bool, detail: String)
signal message_received(message: Dictionary)
signal account_changed(account: Dictionary)
signal presence_changed(online_count: int, players: Array)
## Browser sign-in (Google and others via Firebase): "browser" (waiting), "done" or "failed".
signal social_sign_in_changed(status: String)
## The signed-in account's saved game or stats were loaded from the server.
signal cloud_synced(changed: bool)
## A cup match of yours just opened: press READY before the time runs out (TOURNAMENT_CALL).
signal cup_called(call: Dictionary)
## Your friends, requests, recent players or blocked players changed (see `friends`).
signal friends_changed

const PROFILE_PATH := "user://online_profile.cfg"
## Longest wait between reconnect attempts. The app keeps trying while it wants a connection.
const MAX_RETRY_DELAY_MS := 15000
## A keep-alive goes out this often; mobile networks and proxies drop silent connections.
const HEARTBEAT_MS := 20000
## No message for this long means the connection is dead even if the socket still looks open.
const SILENCE_LIMIT_MS := 50000
## Give up on a connection attempt that has not opened after this long and try again.
const CONNECT_TIMEOUT_MS := 15000
## A roll or move without an answer for this long is sent again, with the same action id.
const ACTION_RETRY_MS := 3000
## After this many tries the app asks the server how the match stands instead.
const ACTION_TRIES := 3
## An open connection the server has not greeted after this long is tried again.
const WELCOME_TIMEOUT_MS := 10000
const SOCIAL_POLL_MS := 3000
const SOCIAL_TIMEOUT_MS := 10 * 60 * 1000
## Saved games are sent to the server at most this often (every turn would be too many requests).
const CLOUD_SAVE_INTERVAL_MS := 4000
## What a match on its own answers. Leaving is also told to the main server.
const MATCH_MESSAGES: Array[String] = [
	"ROLL_REQUEST", "MOVE_REQUEST", "RESYNC_REQUEST", "LEAVE_ROOM", "FORFEIT",
	"CHAT_SEND", "CHAT_HISTORY", "EMOTE", "VOICE_STATE", "VOICE_DATA",
]
## The main server can hear of a match's end before this app does: the match may still say it itself.
const LATE_END_MS := 3000
## Human-readable text for server error codes.
const ERROR_TEXT := {
	"INVALID_CREDENTIALS": "Email or password is incorrect.",
	"EMAIL_IN_USE": "An account with this email already exists. Sign in instead.",
	"INVALID_EMAIL": "Enter a valid email address.",
	"WEAK_PASSWORD": "Password must be at least 8 characters.",
	"ACCOUNT_REQUIRED": "Sign in or create an account to join tournaments.",
	"IN_TOURNAMENT": "You are ready for a cup match. Play it first.",
	"NOT_IN_CUP": "Ask to join this cup first, then you can message the admin.",
	"NO_MATCH_OPEN": "Your cup match isn't open yet. Come back at its start time.",
	"NOT_WATCHABLE": "That match has finished.",
	"ALREADY_REQUESTED": "Your request to join is waiting for the admin.",
	"REQUEST_DECLINED": "The admin declined your request to join this cup.",
	"RATE_LIMITED": "Too many requests. Please wait a moment.",
	"NOT_IN_PARTY": "Team up with a friend first: create a team code or join one.",
	"PARTNER_NOT_HERE": "Wait for your partner to join with your team code.",
}

var _socket := WebSocketPeer.new()
var _server_url := ""
var _display_name := "Guest"
var _reconnect_token := ""
var _session_token := ""
var _hello_sent := false
## True while a socket is open or being opened and must be polled.
var _socket_active := false
var _connected_once := false
var _want_connection := false
var _retry_attempt := 0
var _retry_at_ms := -1
var _connect_started_ms := 0
var _last_rx_ms := 0
var _next_ping_ms := 0
## Sockets we closed that still need polling to finish the close handshake.
var _closing_sockets: Array[WebSocketPeer] = []
## The connection to a match that is played on its own (docs/MATCH_ROOMS.md); null for all others.
var _link: MatchLink = null
## The main server's word that this match ended, kept back for LATE_END_MS, and when it came.
var _late_end: Dictionary = {}
var _late_end_ms := 0
## Shown instead of the generic message when the server closed us on purpose.
var _close_detail := ""

var player_id := ""
var local_seat := -1
var active_match := false
var room_snapshot: Dictionary = {}
## True once the player picked "Keep playing as guest" (this launch only).
var guest_chosen := false
## Signed-in account ({account_id, email, display_name, stats}); empty for guests.
var account: Dictionary = {}
var online_count := 0
var online_players: Array = []
## Live player counts per game mode from the server, e.g. {"classic": 12, "team_up": 4}.
## Empty until the server sends them (older servers never do).
var mode_counts: Dictionary = {}
## The game picked on the online screen ("classic", "quick", "kill" or "snakes_ladders").
var picked_game := "classic"
## The entries coin tables offer, from the server (empty: only free matches), and the one picked.
var coin_entries: Array = []
var picked_entry := 0
## Most recent room invitation not yet answered.
var pending_invite: Dictionary = {}
## Friends, requests, recent players and blocked players from the server (FRIENDS); empty until loaded.
var friends: Dictionary = {}
## Players muted in a match, by player id, for as long as the app runs.
var muted_players: Dictionary = {}
## A friend to invite as soon as the room made for the two of you is ready.
var _invite_when_ready: Dictionary = {}
## Tournament of the match being played (empty for casual matches).
var match_tournament_id := ""
## True while this app watches a cup match live (it has no seat; room_snapshot is that match).
var watching := false
## The latest call to a cup match (TOURNAMENT_CALL) and when it arrived (ticks ms).
var cup_call: Dictionary = {}
var _cup_call_ms := -1
## The server's result of the last online match (MATCH_COMPLETED), with each player's coins.
var last_result: Dictionary = {}
## Sign-in options the connected server offers in the browser (e.g. ["google", "phone"]).
var social_providers: Array = []
## Browser sign-in waiting to finish: its state, URL and start time.
var social_state := ""
var social_url := ""
## Secret the server gave only to this app, needed to collect the sign-in result.
var _social_poll_secret := ""
var _social_started_ms := -1
var _social_next_poll_ms := -1
## True once the account's cloud save was loaded and merged this connection;
## local changes are only uploaded after that, so a newer copy is never overwritten.
var cloud_ready := false
## Slots ("match", "profile") changed on this device and not yet on the server.
var _cloud_dirty: Dictionary = {}
var _cloud_next_ms := 0
## Last known: this device was in an online room (reconnect at launch to continue).
var _was_in_room := false
## How long the server keeps a seat for a player who lost their connection mid-match.
var rejoin_grace_ms := 90000
## Ticks (ms) when this device lost its connection during a match; -1 while connected.
var _offline_since_ms := -1


## The roll or move the server has not answered yet ({} when none). Only one at a time:
## {id, message, sequence, first_ms, sent_ms, tries, resend, check}.
var _pending: Dictionary = {}
## Tap to answer of the last roll (ms), sent with the next one; -1 when there is none.
var _last_roll_ms := -1
## Tests: takes the messages instead of the network, which then counts as connected.
var send_hook := Callable()


func _ready() -> void:
	AppState.token_changed.connect(send_look)
	_load_profile()
	AppState.progress_saved.connect(_on_progress_saved)
	# Signed-in players and players with a match in progress reconnect at launch,
	# so their saved game, stats, tournaments and online match carry on.
	if not _server_url.is_empty() and (not _session_token.is_empty() or _was_in_room):
		call_deferred("ensure_connected")


func _notification(what: int) -> void:
	# Returning from the browser: collect the sign-in result straight away.
	if what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_APPLICATION_RESUMED:
		if is_social_sign_in_pending():
			_social_next_poll_ms = 0
			ensure_connected()
		_check_connection_after_resume()


func _process(_delta: float) -> void:
	_poll_social()
	_flush_cloud()
	_poll_link(Time.get_ticks_msec())
	_poll_action(Time.get_ticks_msec())
	for old in _closing_sockets.duplicate():
		old.poll()
		if old.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			_closing_sockets.erase(old)
	if _retry_at_ms >= 0 and Time.get_ticks_msec() >= _retry_at_ms:
		_retry_at_ms = -1
		_open_socket()
	if not _socket_active:
		return
	_socket.poll()
	var state := _socket.get_ready_state()
	var now := Time.get_ticks_msec()
	if state == WebSocketPeer.STATE_CONNECTING and now - _connect_started_ms > CONNECT_TIMEOUT_MS:
		_drop_socket()
		state = _socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _hello_sent:
			_hello_sent = true
			_last_rx_ms = now
			_next_ping_ms = now + HEARTBEAT_MS
			_send({"type": "HELLO", "six_arms": true, "snakes_ladders": true, "match_rooms": true, "display_name": _display_name, "reconnect_token": _reconnect_token, "session_token": _session_token})
		while _socket.get_available_packet_count() > 0:
			_last_rx_ms = Time.get_ticks_msec()
			var parsed: Variant = JSON.parse_string(_socket.get_packet().get_string_from_utf8())
			if parsed is Dictionary:
				_handle(parsed)
		if _socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			now = Time.get_ticks_msec()
			if not _connected_once and now - _connect_started_ms > CONNECT_TIMEOUT_MS + WELCOME_TIMEOUT_MS:
				# For example refused because too many phones came at once.
				_drop_socket()
			elif now - _last_rx_ms > SILENCE_LIMIT_MS:
				# The network went away without closing the socket (common on phones).
				_drop_socket()
			elif now >= _next_ping_ms:
				_next_ping_ms = now + HEARTBEAT_MS
				_socket.send_text(JSON.stringify({"type": "PING"}))
		state = _socket.get_ready_state()
	if state == WebSocketPeer.STATE_CLOSED:
		_socket_active = false
		_hello_sent = false
		var was_connected := _connected_once
		if was_connected and active_match and _link == null and _offline_since_ms < 0:
			# The server starts holding the seat about when it last heard from us.
			_offline_since_ms = _last_rx_ms if _last_rx_ms > 0 else Time.get_ticks_msec()
		_connected_once = false
		# Keep trying while the player wants to be online: the network or the server
		# may be back any moment, and the server keeps rooms and matches meanwhile.
		if _want_connection:
			_retry_attempt += 1
			_retry_at_ms = Time.get_ticks_msec() + _retry_wait_ms(_retry_attempt)
			var what := "Connection lost. Reconnecting" if was_connected else "Can't reach the online server yet. Trying again"
			_say_connection(false, "%s (attempt %d)..." % [what, _retry_attempt])
		elif was_connected or _want_connection:
			_want_connection = false
			var detail := _close_detail if not _close_detail.is_empty() else "Could not reach the online server. Check the address and try again."
			_close_detail = ""
			_say_connection(false, detail)


## Wait before reconnect attempt `attempt` (1, 2, ...): 1 s, 2 s, 4 s ... up to 15 s.
static func retry_delay_ms(attempt: int) -> int:
	return mini(1000 * (1 << clampi(attempt - 1, 0, 10)), MAX_RETRY_DELAY_MS)


## The same wait, a little different on every phone: after a server restart they would
## otherwise all come back in the same moment, again and again.
static func _retry_wait_ms(attempt: int) -> int:
	return int(retry_delay_ms(attempt) * randf_range(0.6, 1.4))


## Closes the current socket without giving up: the next poll sees it closed and retries.
func _drop_socket() -> void:
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
		_closing_sockets.append(_socket)
	_socket = WebSocketPeer.new()


## Everyone hears about the main server; the board only when its match is played there.
func _say_connection(connected: bool, detail: String) -> void:
	connection_changed.emit(connected, detail)
	if _link == null:
		match_connection_changed.emit(connected, detail)


## Back from the background: reconnect at once, and make sure an open socket still answers.
func _check_connection_after_resume() -> void:
	if _link != null:
		_link.check_now()
	if not _want_connection:
		return
	if _socket_active and _socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_next_ping_ms = 0
		_last_rx_ms = mini(_last_rx_ms, Time.get_ticks_msec() - SILENCE_LIMIT_MS + 8000)
	elif not _socket_active and _retry_at_ms >= 0:
		_retry_at_ms = Time.get_ticks_msec()


## `from_match`: it came over the match's own connection.
func _handle(message: Dictionary, from_match: bool = false) -> void:
	var kind := str(message.get("type", ""))
	if kind == "PONG":
		return
	if kind == "ERROR" and str(message.get("reason", "")) == "UNKNOWN_COMMAND":
		# A server older than this app does not know the keep-alive; nothing for the player to see.
		_last_rx_ms = Time.get_ticks_msec()
		return
	if bool(message.get("spectator", false)):
		_handle_watched(kind, message)
		return
	if not from_match and not _hub_may_say(kind, message):
		return
	if message.get("room") is Dictionary:
		room_snapshot = message.room
		if room_snapshot.get("rejoin_grace_ms") != null:
			rejoin_grace_ms = int(room_snapshot.rejoin_grace_ms)
		if not pending_invite.is_empty() and str(pending_invite.get("room_code", "")) == str(room_snapshot.get("code", "-")):
			pending_invite = {}
	if from_match or _link == null:
		_answer_action(kind, message)
	match kind:
		"WELCOME":
			player_id = str(message.get("player_id", ""))
			_set_coin_entries(message.get("coin_entries", []))
			_reconnect_token = str(message.get("reconnect_token", ""))
			_set_account(message.get("account"))
			if str(message.get("auth_error", "")) == "SESSION_EXPIRED":
				_session_token = ""
			_save_profile()
			_connected_once = true
			_retry_attempt = 0
			if _link == null:
				_offline_since_ms = -1
			if message.get("rejoin_grace_ms") != null:
				rejoin_grace_ms = int(message.rejoin_grace_ms)
			social_providers = message.get("social_sign_in", []) if message.get("social_sign_in") is Array else []
			send_look()
			_say_connection(true, "Connected to RsLUDO online.")
			if is_social_sign_in_pending():
				_social_next_poll_ms = 0
			_start_cloud_sync()
			request_friends()
			# The server follows WELCOME with RESYNC when this player is still in a room.
			if message.has("in_room") and not bool(message.in_room) and not watching:
				# The seat was given up while offline (for example a search that timed out).
				room_snapshot = {}
				active_match = false
			_set_in_room(_link != null)
		"AUTH_OK":
			player_id = str(message.get("player_id", player_id))
			_reconnect_token = str(message.get("reconnect_token", _reconnect_token))
			_session_token = str(message.get("session_token", ""))
			_set_account(message.get("account"))
			_save_profile()
			_finish_social("done")
			send_look()
			_start_cloud_sync()
			request_friends()
		"SOCIAL_SIGN_IN_URL":
			social_state = str(message.get("state", ""))
			_social_poll_secret = str(message.get("poll_secret", ""))
			social_url = str(message.get("url", ""))
			_social_started_ms = Time.get_ticks_msec()
			_social_next_poll_ms = Time.get_ticks_msec() + SOCIAL_POLL_MS
			open_sign_in_page()
			social_sign_in_changed.emit("browser")
		"SOCIAL_LINKED":
			_set_account(message.get("account"))
			_finish_social("done")
		"ERROR":
			var reason := str(message.get("reason", ""))
			if is_social_sign_in_pending() and (reason.begins_with("SOCIAL") or str(message.get("request", "")).begins_with("SOCIAL")):
				_finish_social("failed")
			if str(message.get("request", "")) == "CREATE_ROOM":
				_invite_when_ready = {}
		"FRIENDS":
			friends = message
			friends_changed.emit()
		"LOGGED_OUT":
			_session_token = ""
			cloud_ready = false
			_set_account(null)
			_save_profile()
		"ACCOUNT_DELETED":
			_session_token = ""
			cloud_ready = false
			_cloud_dirty.clear()
			_display_name = AppState.guest_name
			_set_account(null)
			_save_profile()
			_finish_social("done")
		"CLOUD_DATA":
			_merge_cloud(message.get("save"))
		"ACCOUNT", "PROFILE_UPDATED":
			if message.get("account") is Dictionary:
				_set_account(message.account)
			if message.has("display_name"):
				_display_name = str(message.display_name)
				_save_profile()
		"PRESENCE":
			online_count = int(message.get("online_count", 0))
			online_players = message.get("players", []) if message.get("players") is Array else []
			mode_counts = message.get("modes", {}) if message.get("modes") is Dictionary else {}
			presence_changed.emit(online_count, online_players)
		"INVITE":
			# Already there, through the notification or a link.
			if str(message.get("room_code", "")) != str(room_snapshot.get("code", "-")):
				pending_invite = message
		"SESSION_REPLACED":
			_want_connection = false
			_close_detail = "You are now playing on another device."
		"MATCH_STARTED":
			enter_match(message.get("room", room_snapshot))
		"RESYNC":
			if str(room_snapshot.get("status", "")) == "PLAYING" and not active_match:
				enter_match(room_snapshot)
			_set_in_room(str(room_snapshot.get("status", "")) in ["LOBBY", "PLAYING"])
		"ROOM_CREATED", "ROOM_SNAPSHOT", "PARTY_UPDATE":
			if kind == "ROOM_CREATED" and not _invite_when_ready.is_empty():
				_send(_about("INVITE_PLAYER", _invite_when_ready))
				_invite_when_ready = {}
			_set_in_room(str(room_snapshot.get("status", "")) in ["LOBBY", "PLAYING"])
		"MATCH_COMPLETED":
			active_match = false
			last_result = message.get("result") if message.get("result") is Dictionary else {}
			_set_in_room(false)
		"LEFT_ROOM", "ROOM_CLOSED":
			room_snapshot = {}
			active_match = false
			_set_in_room(false)
		"LIVE_SETTINGS":
			_set_coin_entries(message.get("coin_entries", coin_entries))
		"CUP_PRIZES":
			var won := int(message.get("coins", 0))
			if won > 0:
				AppState.add_cup_prize(won)
		"TOURNAMENT_CALL":
			cup_call = message
			_cup_call_ms = Time.get_ticks_msec()
			cup_called.emit(message)
	if kind == "MATCH_STARTED" or (kind == "TOURNAMENT_UPDATE" and _cup_call_answered(message.get("tournament", {}))):
		cup_call = {}
	message_received.emit(message)


## Messages about a match this app watches (marked `spectator` by the server).
func _handle_watched(kind: String, message: Dictionary) -> void:
	if kind == "SPECTATING":
		enter_match(message.get("room", {}), true)
	elif not watching:
		return
	if message.get("room") is Dictionary:
		room_snapshot = message.room
	if kind == "MATCH_COMPLETED":
		active_match = false
	message_received.emit(message)


## True when an update shows the called match is no longer waiting for this player.
func _cup_call_answered(t: Variant) -> bool:
	if cup_call.is_empty() or not t is Dictionary:
		return false
	if str(t.get("tournament_id", "")) != str(cup_call.get("tournament_id", "")):
		return false
	var mine: Variant = t.get("my_match")
	return not mine is Dictionary or str(mine.get("status", "")) != "CHECKIN" or bool(mine.get("ready", false))


## Milliseconds left to press READY for the cup match that called you, or -1.
func cup_call_ms_left() -> int:
	if cup_call.is_empty() or _cup_call_ms < 0:
		return -1
	var left := int(cup_call.get("checkin_ms_left", 0)) - (Time.get_ticks_msec() - _cup_call_ms)
	return left if left > 0 else -1


var _league_result_shown := ""


## Last week's league result, once: {tier, new_tier, place, players, points, coins}, or {}.
func take_league_result() -> Dictionary:
	var result: Variant = account.get("league_result")
	if not result is Dictionary or not is_connected_to_server():
		return {}
	account.erase("league_result")
	_send({"type": "LEAGUE_SEEN"})
	# An account update that was already on its way can bring the same result again.
	var key := "%s:%d" % [str(account.get("account_id", "")), int(result.get("week", -1))]
	if key == _league_result_shown:
		return {}
	_league_result_shown = key
	return result


func _set_coin_entries(value: Variant) -> void:
	coin_entries = []
	if value is Array:
		for entry in value:
			if int(entry) > 0:
				coin_entries.append(int(entry))
	if not (picked_entry in coin_entries):
		picked_entry = 0


func _set_account(value: Variant) -> void:
	var before := str(account.get("account_id", ""))
	account = value if value is Dictionary else {}
	if str(account.get("account_id", "")) != before:
		friends = {}
		friends_changed.emit()
	# Cup prizes won while away: collect them into this app's coins.
	var waiting: Variant = account.get("cup_prizes_waiting", [])
	if waiting is Array and not (waiting as Array).is_empty() and is_connected_to_server():
		_send({"type": "CLAIM_CUP_PRIZES"})
	_book_coin_moves()
	if not account.is_empty():
		_display_name = str(account.get("display_name", _display_name))
	account_changed.emit(account)


# --- Connection ------------------------------------------------------------

func connect_server(url: String, display_name: String) -> Error:
	var clean := url.strip_edges()
	if not (clean.begins_with("ws://") or clean.begins_with("wss://")):
		return ERR_INVALID_PARAMETER
	_server_url = clean
	_display_name = display_name.strip_edges().substr(0, 18)
	if _display_name.is_empty():
		_display_name = "Guest"
	_want_connection = true
	_retry_attempt = 0
	_save_profile()
	if OS.has_feature("web"):
		# Browsers allow sound only after a tap: with the voices ready this early, the
		# taps on the way to a match unlock them.
		VoiceDevice.make()
	return _open_socket()


func _open_socket() -> Error:
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
		_closing_sockets.append(_socket)
	_socket = WebSocketPeer.new()
	_hello_sent = false
	_connected_once = false
	_connect_started_ms = Time.get_ticks_msec()
	var err := _socket.connect_to_url(_server_url)
	_socket_active = err == OK
	if err != OK and _want_connection:
		# Could not even start (for example no network yet): try again shortly.
		_retry_attempt += 1
		_retry_at_ms = Time.get_ticks_msec() + _retry_wait_ms(_retry_attempt)
	return err


## Connects with the saved server address if not connected yet. Returns false when no address is known.
func ensure_connected(display_name: String = "") -> bool:
	if is_connected_to_server() or is_connecting():
		return true
	if _server_url.is_empty():
		return false
	return connect_server(_server_url, display_name if not display_name.is_empty() else _display_name) == OK


func reconnect_server() -> Error:
	if _server_url.is_empty():
		return ERR_UNCONFIGURED
	return connect_server(_server_url, _display_name)


func disconnect_server() -> void:
	_want_connection = false
	_retry_at_ms = -1
	_offline_since_ms = -1
	active_match = false
	local_seat = -1
	room_snapshot = {}
	_drop_link()
	var was_open := _socket_active
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
		# Keep polling the old socket so its close frame is actually sent.
		_closing_sockets.append(_socket)
		_socket = WebSocketPeer.new()
	_socket_active = false
	_hello_sent = false
	_connected_once = false
	if was_open:
		_say_connection(false, "Disconnected from the online server.")


func is_connected_to_server() -> bool:
	return _socket.get_ready_state() == WebSocketPeer.STATE_OPEN and _connected_once


## True only after a live WebSocket connection is established.
func is_available() -> bool:
	return is_connected_to_server()


## The same for the match being played: rolls, moves, chat and voice go out.
func is_match_connected() -> bool:
	return _link.connected if _link != null else is_connected_to_server()


## Mid-match without a connection: about how long the server still keeps this
## player's seat (never more than it really does). -1 while connected or not in a match.
func seat_kept_ms_left() -> int:
	if _offline_since_ms < 0 or not active_match or is_match_connected():
		return -1
	return maxi(0, rejoin_grace_ms - (Time.get_ticks_msec() - _offline_since_ms))


func is_connecting() -> bool:
	return (_socket_active or _retry_at_ms >= 0) and not is_connected_to_server()


func server_url() -> String:
	return _server_url


func is_signed_in() -> bool:
	return not account.is_empty()


## True when the online section should open on the sign-in / sign-up page:
## the server address is known, nobody is signed in, the player has not chosen
## to play as a guest, and no online room or match is waiting for them.
func wants_sign_in_first() -> bool:
	return not _server_url.is_empty() and _session_token.is_empty() and account.is_empty() \
		and not guest_chosen and room_snapshot.is_empty() and not _was_in_room and not active_match


## The server address shipped with this build (empty when players must type one).
func built_in_server_url() -> String:
	return str(ProjectSettings.get_setting("rsludo/online/server_url", ""))


func display_name() -> String:
	return _display_name


# --- Requests --------------------------------------------------------------

func register_account(email: String, password: String, name: String) -> void:
	_send({"type": "REGISTER", "email": email.strip_edges(), "password": password, "display_name": name.strip_edges()})
## Email and password in one step: signs in, or creates the account when the email is
## new (the new account keeps the player's current name).
func continue_with_email(email: String, password: String) -> void:
	_send({"type": "EMAIL_CONTINUE", "email": email.strip_edges(), "password": password, "display_name": _display_name})
func sign_in(email: String, password: String) -> void:
	_send({"type": "LOGIN", "email": email.strip_edges(), "password": password})
func sign_out() -> void:
	_send({"type": "LOGOUT", "session_token": _session_token})
func change_password(old_password: String, new_password: String) -> void:
	_send({"type": "CHANGE_PASSWORD", "old_password": old_password, "new_password": new_password})
## Deletes the signed-in account for good; the server answers ACCOUNT_DELETED.
func delete_account(password: String) -> void:
	_send({"type": "DELETE_ACCOUNT", "password": password})
## Accounts with Google linked: signing in once more on the server's page confirms it.
func delete_account_with_social() -> void:
	if OS.has_feature("web"):
		SignInWindow.prepare_web()
	_send({"type": "SOCIAL_SIGN_IN_START", "delete": true})
func update_display_name(name: String) -> void:
	_send({"type": "UPDATE_PROFILE", "display_name": name.strip_edges()})
## Tells the server which token your pawns wear, so other players see it too.
func send_look() -> void:
	if is_connected_to_server():
		_send({"type": "SET_LOOK", "look": AppState.token_look, "avatar": AppState.avatar})
## How a player in a room looks: the token, and the male or female avatar if they chose one.
static func look_of(player: Dictionary) -> String:
	return Rewards.look_with(str(player.get("look", "classic")), str(player.get("avatar", "")))
func request_account() -> void: _send({"type": "ACCOUNT"})

## Starts sign-in with Google (or Facebook, Microsoft, phone, as the server offers)
## through Firebase, or links it to the signed-in account. The server replies with
## the URL of its sign-in page, which opens in the system browser.
func social_sign_in(link: bool = false) -> void:
	if OS.has_feature("web"):
		SignInWindow.prepare_web()
	_send({"type": "SOCIAL_SIGN_IN_START", "link": link})
func unlink_social() -> void: _send({"type": "UNLINK_SOCIAL"})
func cancel_social_sign_in() -> void:
	_finish_social("failed")
func is_social_sign_in_pending() -> bool:
	return not social_state.is_empty()
func has_social_sign_in() -> bool:
	return not social_providers.is_empty()
## Opens (or re-opens) the sign-in page as a pop-up over the game: a small window on
## the web (it closes itself when sign-in ends), a Chrome Custom Tab on Android (the page
## hands the player back to the app with rsludo://signin), else the browser.
func open_sign_in_page() -> void:
	if social_url.is_empty():
		return
	if OS.has_feature("web"):
		if not SignInWindow.open_web(social_url):
			OS.shell_open(social_url)
		return
	if OS.get_name() == "Android":
		var url := SignInWindow.with_app_return(social_url)
		if not SignInWindow.open_android(url):
			OS.shell_open(url)
		return
	OS.shell_open(social_url)
func request_online_players() -> void: _send({"type": "ONLINE_PLAYERS"})
## scope: "all" for everyone, "friends" for you and the players you have played online with.
func request_league() -> void: _send({"type": "LEAGUE"})
func request_leaderboard(scope: String = "all") -> void: _send({"type": "LEADERBOARD", "scope": scope})
func request_history() -> void: _send({"type": "MY_HISTORY"})
func invite_player(target_id: String) -> void: _send({"type": "INVITE_PLAYER", "player_id": target_id})

# --- Friends, blocking and reports ---
# `player` is {player_id and/or account_id, display_name}, from any list the server sent.

func request_friends() -> void: _send({"type": "FRIENDS"})
func add_friend(player: Dictionary) -> void: _send(_about("FRIEND_REQUEST", player))
func accept_friend(player: Dictionary) -> void: _send(_about("FRIEND_ACCEPT", player))
func decline_friend(player: Dictionary) -> void: _send(_about("FRIEND_DECLINE", player))
func remove_friend(player: Dictionary) -> void: _send({"type": "FRIEND_REMOVE", "account_id": str(_entry("friends", player).get("account_id", ""))})
func block_player(player: Dictionary) -> void: _send(_about("BLOCK_PLAYER", player))
func unblock_player(player: Dictionary) -> void: _send(_about("UNBLOCK_PLAYER", _entry("blocked", player)))
func report_player(player: Dictionary, reason: String, note: String) -> void:
	var message := _about("REPORT_PLAYER", player)
	message["reason"] = reason
	message["note"] = note
	_send(message)
func admin_list_reports() -> void: _send({"type": "ADMIN_REPORTS"})
func admin_answer_report(report_id: String, action: String) -> void: _send({"type": "ADMIN_REPORT_ACTION", "report_id": report_id, "action": action})


static func _about(kind: String, player: Dictionary) -> Dictionary:
	var message := {"type": kind}
	for key in ["player_id", "account_id"]:
		if player.get(key) != null and not str(player[key]).is_empty():
			message[key] = str(player[key])
	return message


## The player's entry in one of the lists in `friends`, or {}.
func _entry(list: String, player: Dictionary) -> Dictionary:
	for row in friends.get(list, []):
		for key in ["player_id", "account_id"]:
			if row is Dictionary and row.get(key) != null and player.get(key) != null and str(row[key]) == str(player[key]):
				return row
	return {}


func is_friend(player: Dictionary) -> bool:
	return not _entry("friends", player).is_empty()


func is_blocked(player: Dictionary) -> bool:
	return not _entry("blocked", player).is_empty()


func friend_requests_waiting() -> int:
	return (friends.get("requests", []) as Array).size()


## One-tap invite: to the room you wait in, or to a new 2-player room. False when you
## are searching or in a match.
func invite_friend(player: Dictionary) -> bool:
	if room_snapshot.is_empty() or str(room_snapshot.get("status", "")) == "COMPLETED":
		_invite_when_ready = player
		create_room(2)
		return true
	if str(room_snapshot.get("status", "")) == "LOBBY" and not bool(room_snapshot.get("quick", false)) and room_snapshot.get("tournament_id") == null:
		_send(_about("INVITE_PLAYER", player))
		return true
	return false


func accept_invite() -> void:
	if pending_invite.is_empty():
		return
	join_room(str(pending_invite.get("room_code", "")))
	pending_invite = {}
func decline_invite() -> void:
	if pending_invite.is_empty():
		return
	_send({"type": "DECLINE_INVITE", "player_id": str(pending_invite.get("from_player_id", ""))})
	pending_invite = {}

func create_room(player_count: int, team: bool = false, quick_game: bool = false, kill_game: bool = false, snakes_game: bool = false) -> void: _send(_room_request("CREATE_ROOM", player_count, team, quick_game, kill_game, snakes_game))
func join_room(room_code: String) -> void: _send({"type": "JOIN_ROOM", "code": room_code.strip_edges().to_upper()})
func quick_match(player_count: int, team: bool = false, quick_game: bool = false, kill_game: bool = false, entry: int = 0, snakes_game: bool = false) -> void:
	var message := _room_request("QUICK_MATCH", player_count, team, quick_game, kill_game, snakes_game)
	if entry > 0 and not message.team:
		message["entry"] = entry
	_send(message)


## Why you cannot play for `entry` coins right now, or "" when you can.
func entry_problem(entry: int) -> String:
	if entry <= 0:
		return ""
	if not (entry in coin_entries):
		return "That entry is not available."
	if not is_signed_in():
		return "Sign in to play for coins."
	if AppState.coins < entry:
		return "You need %d more coins for this entry." % (entry - AppState.coins)
	return ""


## Books entries and prizes waiting in the account, once this device has the account's
## saved coins (booking earlier could be undone by them), and tells the server.
func _book_coin_moves() -> void:
	var waiting: Variant = account.get("coin_moves", [])
	if not cloud_ready or not waiting is Array or (waiting as Array).is_empty() or not is_connected_to_server():
		return
	var ids := AppState.book_coin_moves(waiting)
	account["coin_moves"] = []
	_send({"type": "COIN_MOVES_DONE", "ids": ids})


## Your entry and prize in the last online match: {"entry", "prize"}; zeros for a free match.
func table_result() -> Dictionary:
	var entry := int(last_result.get("entry", 0))
	for row in last_result.get("players", []):
		if entry > 0 and row is Dictionary and str(row.get("player_id", "")) == player_id:
			return {"entry": entry, "prize": int(row.get("prize", 0))}
	return {"entry": 0, "prize": 0}



## A CREATE_ROOM or QUICK_MATCH message. Team Up needs 4 players; Quick mode (2 pawns,
## first home wins), 1 Kill Win and Snakes & Ladders are never sent with Team Up.
static func _room_request(kind: String, player_count: int, team: bool, quick_game: bool, kill_game: bool = false, snakes_game: bool = false) -> Dictionary:
	var message := {"type": kind, "player_count": player_count, "team": team and player_count == 4 and not snakes_game}
	if snakes_game:
		message["snakes_game"] = true
	elif quick_game and not message.team:
		message["quick_game"] = true
	elif kill_game and not message.team:
		message["kill_game"] = true
	return message
## Team Up with a friend: a private two-player party; the partner joins with its code.
func create_party() -> void: _send({"type": "CREATE_PARTY"})
## Both partners are here: search for two opponents together.
func party_search() -> void: _send({"type": "PARTY_SEARCH"})
## Stops the pair's search; both go back to waiting together.
func party_cancel() -> void: _send({"type": "PARTY_CANCEL"})
func set_ready(ready: bool) -> void: _send({"type": "SET_READY", "ready": ready})
func start_match() -> void: _send({"type": "START_MATCH"})
func request_resync() -> void: _send({"type": "RESYNC_REQUEST"})
## Both return false when nothing was sent: no connection, or one is still waiting for its answer.
func roll() -> bool: return _act({"type": "ROLL_REQUEST"})
func move_pawn(pawn_index: int) -> bool: return _act({"type": "MOVE_REQUEST", "pawn_index": pawn_index})
func leave_room() -> void:
	_pending = {}
	_send({"type": "LEAVE_ROOM"})
	_drop_link()
func forfeit() -> void:
	_pending = {}
	active_match = false
	_set_in_room(false)
	_send({"type": "FORFEIT"})
	_drop_link()
func rematch() -> void: _send({"type": "REMATCH"})

func list_tournaments() -> void: _send({"type": "TOURNAMENT_LIST"})
func tournament_detail(tournament_id: String) -> void: _send({"type": "TOURNAMENT_DETAIL", "tournament_id": tournament_id})
func tournament_register(tournament_id: String) -> void: _send({"type": "TOURNAMENT_REGISTER", "tournament_id": tournament_id})
func tournament_withdraw(tournament_id: String) -> void: _send({"type": "TOURNAMENT_WITHDRAW", "tournament_id": tournament_id})
## READY for your open cup match; it starts once your opponent is ready too.
func tournament_ready(tournament_id: String) -> void: _send({"type": "TOURNAMENT_READY", "tournament_id": tournament_id})
func request_cup_points() -> void: _send({"type": "TOURNAMENT_POINTS"})
## Watch a cup match live. The board opens when the server answers SPECTATING.
func watch_match(room_id: String) -> void: _send({"type": "SPECTATE", "room_id": room_id})
func stop_watching() -> void:
	if watching:
		_send({"type": "STOP_SPECTATING"})
	watching = false
	active_match = false
	room_snapshot = {}
	match_tournament_id = ""
	local_seat = -1


## True for the game's admin, who sets up cups (the server decides).
func is_admin() -> bool:
	return bool(account.get("is_admin", false))


## Admin: a new cup. Times are UTC ISO strings; round_times has one entry per round.
## prizes: coins for "champion", "runner_up" and each losing "semi_finalist".
func admin_create_tournament(cup_name: String, capacity: int, closes_at: String, round_times: Array, prizes: Dictionary) -> void:
	_send({"type": "ADMIN_CREATE_TOURNAMENT", "name": cup_name, "capacity": capacity, "starts_at": closes_at, "round_times": round_times, "prize_coins": prizes})


## Messages with the admin about a cup. The admin passes the player's account id.
func send_cup_message(tournament_id: String, text: String, to_account_id: String = "") -> void:
	var message := {"type": "CUP_MESSAGE_SEND", "tournament_id": tournament_id, "text": text}
	if not to_account_id.is_empty():
		message["account_id"] = to_account_id
	_send(message)
func request_cup_messages(tournament_id: String, account_id: String = "") -> void:
	var message := {"type": "CUP_MESSAGES", "tournament_id": tournament_id}
	if not account_id.is_empty():
		message["account_id"] = account_id
	_send(message)
## Admin: changes live settings for every player (see LiveSettings and LivePanel).
func admin_change_live_settings(changes: Dictionary) -> void: _send({"type": "ADMIN_LIVE_SETTINGS", "changes": changes})
## Admin: how the server is doing (see HealthPanel).
func admin_server_health() -> void: _send({"type": "ADMIN_HEALTH"})
func admin_list_tournaments() -> void: _send({"type": "ADMIN_TOURNAMENTS"})
func admin_approve_request(tournament_id: String, account_id: String) -> void: _send({"type": "ADMIN_APPROVE_REQUEST", "tournament_id": tournament_id, "account_id": account_id})
func admin_decline_request(tournament_id: String, account_id: String) -> void: _send({"type": "ADMIN_DECLINE_REQUEST", "tournament_id": tournament_id, "account_id": account_id})
func admin_start_tournament(tournament_id: String) -> void: _send({"type": "ADMIN_START_TOURNAMENT", "tournament_id": tournament_id})
func admin_cancel_tournament(tournament_id: String) -> void: _send({"type": "ADMIN_CANCEL_TOURNAMENT", "tournament_id": tournament_id})


func _poll_social() -> void:
	if social_state.is_empty() or _social_next_poll_ms < 0 or Time.get_ticks_msec() < _social_next_poll_ms:
		return
	if Time.get_ticks_msec() - _social_started_ms > SOCIAL_TIMEOUT_MS:
		_finish_social("failed")
		return
	_social_next_poll_ms = Time.get_ticks_msec() + SOCIAL_POLL_MS
	if is_connected_to_server():
		_send({"type": "SOCIAL_SIGN_IN_POLL", "state": social_state, "poll_secret": _social_poll_secret})


func _finish_social(status: String) -> void:
	if social_state.is_empty():
		return
	social_state = ""
	social_url = ""
	_social_poll_secret = ""
	_social_started_ms = -1
	_social_next_poll_ms = -1
	social_sign_in_changed.emit(status)


## Text to show for an ERROR message from the server.
static func error_text(message: Dictionary) -> String:
	var reason := str(message.get("reason", ""))
	if ERROR_TEXT.has(reason):
		return ERROR_TEXT[reason]
	return str(message.get("message", "Online request failed."))


## Sends a request that has no helper here (used by the match chat and voice chat).
func send_request(message: Dictionary) -> void:
	_send(message)


func _action_id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


# --- One roll or move at a time ---------------------------------------------
# tap -> waiting -> answered (MATCH_EVENT or ERROR with the same action id)
#           |-- no answer: the same action again, up to ACTION_TRIES, then ask how the match stands
#           '-- connection lost: after RESYNC the same action again, if the match still waits for it
# The server answers a repeated action id with its first result, so nothing is rolled twice.

func _act(message: Dictionary) -> bool:
	if not _pending.is_empty() or not (is_match_connected() or send_hook.is_valid()):
		return false
	var now := Time.get_ticks_msec()
	message["action_id"] = _action_id()
	var first := message.duplicate()
	if message.type == "ROLL_REQUEST" and _last_roll_ms >= 0:
		first["last_ms"] = _last_roll_ms
		_last_roll_ms = -1
	_pending = {"id": message.action_id, "message": message, "sequence": _room_sequence(), "first_ms": now, "sent_ms": now, "tries": 1, "resend": false, "check": false}
	_send(first)
	return true


## True while a roll or move waits for the server's answer.
func action_pending() -> bool:
	return not _pending.is_empty()


## How long the player has been waiting for that answer (ms), 0 when nothing is waiting.
func action_waited_ms() -> int:
	return 0 if _pending.is_empty() else Time.get_ticks_msec() - int(_pending.first_ms)


func _room_sequence() -> int:
	return sequence_of(room_snapshot)


## How many steps a room's match has played, or -1 without a match.
static func sequence_of(room: Dictionary) -> int:
	var state: Variant = room.get("state")
	return int(state.get("sequence", -1)) if state is Dictionary else -1


func _poll_action(now: int) -> void:
	if _pending.is_empty():
		return
	if not is_match_connected() and not send_hook.is_valid():
		_pending.resend = true
		return
	if now - int(_pending.sent_ms) < ACTION_RETRY_MS:
		return
	if int(_pending.tries) < ACTION_TRIES:
		_send_action_again()
	else:
		_pending.sent_ms = now
		_pending.check = true
		request_resync()


## The step it was meant for goes along, so a late copy can never play a later turn.
func _send_action_again() -> void:
	_pending.tries = int(_pending.tries) + 1
	_pending.sent_ms = Time.get_ticks_msec()
	_pending.resend = false
	var again: Dictionary = _pending.message.duplicate()
	again["sequence"] = _pending.sequence
	_send(again)


## Ends the wait when this message answers the roll or move, or makes it pointless.
func _answer_action(kind: String, message: Dictionary) -> void:
	if _pending.is_empty():
		return
	var about := str(message.get("action_id", ""))
	match kind:
		"ERROR":
			# Older servers only say which kind of request it was.
			if about == _pending.id or (about.is_empty() and str(message.get("request", "")) == _pending.message.type):
				_pending = {}
		"MATCH_EVENT":
			if about == _pending.id:
				if int(_pending.tries) == 1 and _pending.message.type == "ROLL_REQUEST":
					_last_roll_ms = action_waited_ms()
				_pending = {}
			elif not bool(message.get("duplicate", false)) and not _only_forfeits(message.get("events", [])):
				# The turn timer played it first, or an older server that sends no action id.
				_pending = {}
		"RESYNC":
			if str(room_snapshot.get("status", "")) != "PLAYING" or _room_sequence() != int(_pending.sequence) or bool(_pending.check):
				_pending = {}
			elif bool(_pending.resend):
				_send_action_again()
		"WELCOME":
			if message.has("in_room") and not bool(message.in_room):
				_pending = {}
			else:
				_pending.sent_ms = Time.get_ticks_msec()
		"MATCH_STARTED", "MATCH_COMPLETED", "LEFT_ROOM", "ROOM_CLOSED", "SESSION_REPLACED":
			_pending = {}


## Another player leaving does not answer your roll.
static func _only_forfeits(events: Variant) -> bool:
	if not events is Array or (events as Array).is_empty():
		return false
	for event in events:
		if not event is Dictionary or str(event.get("type", "")) != "PLAYER_FORFEITED":
			return false
	return true


func _send(message: Dictionary) -> void:
	if send_hook.is_valid():
		send_hook.call(message)
		return
	if _link != null and str(message.get("type", "")) in MATCH_MESSAGES:
		_link.send(message)
		if not str(message.type) in ["LEAVE_ROOM", "FORFEIT"]:
			return
	if _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		_say_connection(false, "Connect to the online server first.")
		return
	_socket.send_text(JSON.stringify(message))


# --- A match on its own -----------------------------------------------------
# The main server makes the match and counts it; the match itself answers on a second
# connection. While that is open, the board listens to the match alone.

func _open_link(own: Dictionary) -> void:
	var id := str(own.get("match_id", ""))
	if _link != null and _link.match_id == id:
		_link.ticket = str(own.get("ticket", ""))
		return
	_drop_link()
	_link = MatchLink.new(_closing_sockets)
	_link.changed.connect(_on_link_changed)
	_link.message_received.connect(_on_link_message)
	_link.open(_server_url, id, str(own.get("ticket", "")))


func _drop_link() -> void:
	_late_end = {}
	if _link == null:
		return
	var link := _link
	_link = null
	link.close()


func _poll_link(now: int) -> void:
	if _link == null:
		return
	_link.poll(now)
	if not _late_end.is_empty() and now - _late_end_ms > LATE_END_MS:
		var message := _late_end
		_drop_link()
		_handle(message)


func _on_link_changed(connected: bool, detail: String) -> void:
	if connected:
		_offline_since_ms = -1
	elif active_match and _offline_since_ms < 0 and _link != null and _link.last_rx_ms > 0:
		_offline_since_ms = _link.last_rx_ms
	match_connection_changed.emit(connected, detail)


func _on_link_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"WELCOME":
			if message.get("rejoin_grace_ms") != null:
				rejoin_grace_ms = int(message.rejoin_grace_ms)
			_answer_action("WELCOME", {"in_room": true})
			if bool(message.get("restarted", false)):
				message_received.emit({"type": "WELCOME", "in_room": true, "restarted": true})
			return
		"LEFT_ROOM":
			return
		"SESSION_REPLACED":
			# On another device now; the main server says so too.
			_drop_link()
			return
		"ERROR":
			if str(message.get("reason", "")) == "TICKET_INVALID":
				if is_connected_to_server():
					_socket.send_text(JSON.stringify({"type": "RESYNC_REQUEST"}))
				return
	var late := _late_end
	_handle(message, true)
	if str(room_snapshot.get("status", "")) == "COMPLETED":
		_drop_link()
		if late.get("room") is Dictionary:
			room_snapshot = late.room


static func _match_of(message: Dictionary) -> String:
	var room: Variant = message.get("room")
	return str(room.get("match_id", "")) if room is Dictionary and room.get("match_id") != null else ""


## Whether a message from the main server counts right now. About a match on its own it only
## says where that is, and that it is over; everything between comes from the match.
func _hub_may_say(kind: String, message: Dictionary) -> bool:
	if message.get("own") is Dictionary:
		if str(message.own.get("match_id", "")) == str(last_result.get("match_id", "-")):
			return false # Just finished; the main server has not counted it yet.
		_open_link(message.own)
		_set_in_room(true)
		return kind == "MATCH_STARTED"
	if _link == null:
		if kind == "MATCH_COMPLETED" and _match_of(message) == str(last_result.get("match_id", "-")):
			room_snapshot = message.room # The result is on the screen already.
			return false
		return true
	if kind in ["LEFT_ROOM", "ROOM_CLOSED", "SESSION_REPLACED"]:
		_drop_link()
		return true
	if kind == "WELCOME" and message.has("in_room") and not bool(message.in_room):
		if _link.connected:
			message["in_room"] = true
		else:
			_drop_link()
		return true
	if not message.get("room") is Dictionary:
		return true
	if _match_of(message) != _link.match_id:
		_drop_link()
		return true
	if str(message.room.get("status", "")) != "COMPLETED":
		return false
	if _link.connected:
		_late_end = message
		_late_end_ms = Time.get_ticks_msec()
		return false
	_drop_link()
	return true


# --- Cloud save ------------------------------------------------------------
# A signed-in player's unfinished offline match and stats are kept on the server,
# so they are not lost with the phone and continue on any device.

func _start_cloud_sync() -> void:
	cloud_ready = false
	if is_signed_in():
		_send({"type": "CLOUD_LOAD"})


func _merge_cloud(save: Variant) -> void:
	var remote: Dictionary = save if save is Dictionary else {}
	var changed := false
	if AppState.merge_cloud_match(remote.get("match")):
		changed = true
		_cloud_dirty.erase("match")
	elif not AppState.saved_match.is_empty():
		_cloud_dirty["match"] = true
	if AppState.merge_cloud_profile(remote.get("profile")):
		changed = true
		_cloud_dirty.erase("profile")
	elif AppState.profile_saved_at > float((remote.get("profile", {}) if remote.get("profile") is Dictionary else {}).get("saved_at", 0.0)):
		_cloud_dirty["profile"] = true
	cloud_ready = true
	_book_coin_moves()
	_cloud_next_ms = 0
	cloud_synced.emit(changed)


func _on_progress_saved(slot: String) -> void:
	_cloud_dirty[slot] = true


## Sends changed slots once the account's copy was merged, at most every few seconds.
func _flush_cloud() -> void:
	if _cloud_dirty.is_empty() or not cloud_ready or not is_signed_in() or not is_connected_to_server():
		return
	if Time.get_ticks_msec() < _cloud_next_ms:
		return
	var save := {}
	if _cloud_dirty.has("match"):
		save["match"] = AppState.saved_match.duplicate(true)
	if _cloud_dirty.has("profile"):
		save["profile"] = AppState.profile_cloud_data()
	_cloud_dirty.clear()
	_cloud_next_ms = Time.get_ticks_msec() + CLOUD_SAVE_INTERVAL_MS
	_send({"type": "CLOUD_SAVE", "save": save})


## True when there are local changes the server does not have yet.
func has_unsynced_progress() -> bool:
	return not _cloud_dirty.is_empty()


func _set_in_room(value: bool) -> void:
	if _was_in_room == value:
		return
	_was_in_room = value
	_save_profile()


# --- Matches ---------------------------------------------------------------

## Builds the local match setup from a server room and opens the board.
## Works from any screen, so tournament matches start even from the home screen.
## With `watch`, the board only shows the match (no seat, no dice or pawns to tap).
func enter_match(room: Dictionary, watch: bool = false) -> bool:
	last_result = {}
	var players: Array = room.get("players", [])
	var count := int(room.get("player_count", players.size()))
	var snakes := bool(room.get("snakes_game", false))
	var config := MatchConfig.create(SnakesLaddersMode.ID if snakes else ClassicMode.ID, count)
	if config == null:
		return false
	local_seat = -1
	for data in players:
		if not data is Dictionary:
			continue
		var seat := int(data.get("seat", -1))
		var player := config.player_at_seat(seat)
		if player != null:
			player.display_name = str(data.get("display_name", "Guest"))
			player.look = look_of(data)
		if str(data.get("player_id", "")) == player_id:
			local_seat = seat
			if player != null and not watch:
				player.look = AppState.my_look()
	if watch:
		local_seat = -1
	elif local_seat < 0:
		return false
	config.owner_seat = maxi(local_seat, 0)
	# Team Up rooms: partners sit opposite (Red and Yellow against Green and Blue).
	config.team_mode = bool(room.get("team", false)) and count == 4
	config.friendly_capture = false
	config.rules.first_capture_wins = bool(room.get("kill_game", false))
	AppState.match_config = config
	AppState.resume_match = {}
	room_snapshot = room
	active_match = true
	watching = watch
	if not watch:
		_set_in_room(true)
	match_tournament_id = str(room.get("tournament_id", "")) if room.get("tournament_id") != null else ""
	SceneRouter.goto("snl_online_game" if snakes else "game")
	return true


# --- Saved settings ----------------------------------------------------------

func _load_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) == OK:
		_reconnect_token = str(cfg.get_value("online", "reconnect_token", ""))
		_session_token = str(cfg.get_value("online", "session_token", ""))
		_server_url = str(cfg.get_value("online", "server_url", ""))
		_display_name = str(cfg.get_value("online", "display_name", "Guest"))
		_set_coin_entries(cfg.get_value("online", "coin_entries", []))
		_was_in_room = bool(cfg.get_value("online", "in_room", false))
	if _server_url.is_empty():
		_server_url = str(ProjectSettings.get_setting("rsludo/online/server_url", ""))


func _save_profile() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("online", "reconnect_token", _reconnect_token)
	cfg.set_value("online", "session_token", _session_token)
	cfg.set_value("online", "server_url", _server_url)
	cfg.set_value("online", "display_name", _display_name)
	cfg.set_value("online", "coin_entries", coin_entries)
	cfg.set_value("online", "in_room", _was_in_room)
	cfg.save(PROFILE_PATH)


## Coins the server gave you for the last online match, or -1 when it has not said.
func coins_from_last_result() -> int:
	for row in last_result.get("players", []):
		if row is Dictionary and str(row.get("player_id", "")) == player_id and row.has("coins"):
			return maxi(0, int(row.coins))
	return -1


## True when bots played in the current or last online match (those pay half the coins).
func match_had_bots() -> bool:
	if bool(last_result.get("bots", false)):
		return true
	for p in room_snapshot.get("players", []):
		if p is Dictionary and bool(p.get("bot", false)):
			return true
	return false
