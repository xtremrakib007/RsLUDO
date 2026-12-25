extends "res://tests/test_case.gd"
## Online chat, emoji reactions and voice chat (client side).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _tone(seconds: float, rate: float, amplitude: float, freq: float = 440.0) -> PackedVector2Array:
	var frames := PackedVector2Array()
	var n := int(seconds * rate)
	frames.resize(n)
	for i in n:
		var v := sin(TAU * freq * i / rate) * amplitude
		frames[i] = Vector2(v, v)
	return frames


func test_voice_codec_round_trip_keeps_speech() -> void:
	var samples := PackedFloat32Array()
	for i in 4000:
		samples.append(sin(TAU * 300.0 * i / 16000.0) * 0.5 + sin(TAU * 1100.0 * i / 16000.0) * 0.2)
	var packed := VoiceCodec.encode(samples)
	assert_eq(packed.size(), VoiceCodec.HEADER + 2000, "4 bits a sample plus a small header")
	var back := VoiceCodec.decode(packed)
	assert_eq(back.size(), samples.size(), "same number of samples")
	var err := 0.0
	for i in samples.size():
		err += (samples[i] - back[i]) * (samples[i] - back[i])
	err = sqrt(err / samples.size())
	assert_true(err < 0.03, "decoded audio is close to the original (error %f)" % err)
	assert_true(VoiceCodec.decode(PackedByteArray([1, 2])).is_empty(), "short data is ignored")
	# Base64 of a quarter second stays well under the server's frame limit.
	assert_true(Marshalls.raw_to_base64(packed).length() < 6000, "fits the server's limit")


func test_downsampler_gives_16khz_whatever_the_piece_size() -> void:
	var whole := VoiceCodec.Downsampler.new(48000.0)
	var tone := _tone(0.5, 48000.0, 0.4)
	var a := whole.push(tone)
	var pieces := VoiceCodec.Downsampler.new(48000.0)
	var b := PackedFloat32Array()
	var i := 0
	while i < tone.size():
		b.append_array(pieces.push(tone.slice(i, i + 777)))
		i += 777
	assert_eq(a.size(), 8000, "half a second at 16 kHz")
	assert_eq(b.size(), a.size(), "pieces give the same result")
	var odd := VoiceCodec.Downsampler.new(44100.0).push(_tone(1.0, 44100.0, 0.4))
	assert_true(absi(odd.size() - 16000) <= 1, "44.1 kHz also becomes 16 kHz (got %d)" % odd.size())


func test_voice_is_sent_only_while_talking() -> void:
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.half_duplex = false
	tree.root.add_child(voice)
	voice.mic = true
	voice.listening = true
	var rate := AudioServer.get_mix_rate()
	voice.feed_microphone(_tone(1.0, rate, 0.0))
	assert_eq(sent.size(), 0, "silence is not sent")
	voice.feed_microphone(_tone(0.5, rate, 0.3))
	var talking := sent.size()
	# Two loud pieces, plus the quiet piece just before them so the first word is whole.
	assert_eq(talking, 3, "speech is sent with one piece before it")
	assert_true(voice.is_speaking("me"), "the player shows as talking")
	for message in sent:
		assert_eq(str(message.type), "VOICE_DATA", "voice frames")
	voice.feed_microphone(_tone(2.0, rate, 0.0))
	assert_eq(sent.size(), talking + VoiceChat.HANGOVER_FRAMES, "a short tail after the voice stops, then nothing")
	assert_false(voice.is_speaking("me"), "no longer talking")
	var seqs := sent.map(func(m: Dictionary) -> int: return int(m.seq))
	for k in range(1, seqs.size()):
		assert_eq(seqs[k], seqs[k - 1] + 1, "frames are numbered in order")
	voice.queue_free()
	await tree.process_frame


func test_voice_from_others_plays_and_can_be_muted() -> void:
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	tree.root.add_child(voice)
	var samples := PackedFloat32Array()
	samples.resize(4000)
	var frame := {"type": "VOICE_DATA", "player_id": "p2", "seat": 1, "seq": 1, "data": Marshalls.raw_to_base64(VoiceCodec.encode(samples))}
	voice.receive(frame)
	assert_false(voice.is_speaking("p2"), "nothing is played while voice chat is off")
	voice.set_listening(true)
	assert_eq(str(sent.back().type), "VOICE_STATE", "the server is told voice is on")
	assert_true(bool(sent.back().listening) and not bool(sent.back().mic), "listening without the mic")
	voice.receive(frame)
	assert_true(voice.is_speaking("p2"), "a received voice plays")
	assert_true(voice.speaker_ids().has("p2"), "one player per speaker")
	# While someone is heard the phone does not send its microphone (no echo loop).
	voice.mic = true
	voice.half_duplex = true
	var before := sent.size()
	voice.feed_microphone(_tone(0.5, AudioServer.get_mix_rate(), 0.3))
	assert_eq(sent.size(), before, "half duplex while others talk")
	voice.mic = false
	voice.set_muted("p2", true)
	assert_false(voice.is_speaking("p2"), "muting stops their voice at once")
	voice.receive(frame)
	assert_false(voice.is_speaking("p2"), "a muted player is not played")
	var stream_held := VoiceChat._retired_streams.size()
	voice.set_listening(false)
	assert_true(voice.speaker_ids().is_empty(), "turning voice off frees the players")
	# Freeing a voice's stream while the audio thread still plays it can freeze the sound.
	assert_eq(VoiceChat._retired_streams.size(), stream_held + 1, "the stopped voice's stream is held a moment longer")
	voice.queue_free()
	await tree.process_frame


func test_voice_input_is_enabled_and_android_may_ask_for_the_microphone() -> void:
	assert_true(bool(ProjectSettings.get_setting("audio/driver/enable_input", false)), "microphone input is enabled")
	var presets := FileAccess.get_file_as_string("res://export_presets.cfg")
	var android_presets := presets.count("platform=\"Android\"")
	assert_true(android_presets >= 1, "there are Android presets")
	assert_eq(presets.count("permissions/record_audio=true"), android_presets, "every Android build may ask for the microphone")


func test_emote_icons_cover_the_server_list() -> void:
	var server := FileAccess.get_file_as_string("res://server/src/chat.js")
	for id in EmoteIcon.IDS:
		assert_true(server.contains("\"%s\"" % id), "%s is allowed by the server" % id)
		assert_true(EmoteIcon.NAMES.has(id), "%s has a name" % id)


func _online_room() -> Dictionary:
	return {
		"room_id": "r1", "code": "ABCD1234", "status": "PLAYING", "player_count": 2, "host_id": "me",
		"players": [
			{"player_id": "me", "display_name": "Me", "seat": 0, "ready": true, "connected": true},
			{"player_id": "p2", "display_name": "Rival", "seat": 2, "ready": true, "connected": true},
		],
		"state": {"seats": [0, 2], "progress": {"0": [-1, -1, -1, -1], "2": [-1, -1, -1, -1]}, "turn_index": 0, "phase": 0, "last_roll": 0, "finish_order": [], "sequence": 0},
		"turn_ms_left": 30000,
	}


func test_online_board_has_chat_reactions_and_mute() -> void:
	var saved_player := OnlineService.player_id
	OnlineService.player_id = "me"
	var room := _online_room()
	var config := MatchConfig.create(ClassicMode.ID, 2)
	config.owner_seat = 0
	AppState.match_config = config
	OnlineService.room_snapshot = room
	OnlineService.local_seat = 0
	OnlineService.active_match = true
	var scene: PackedScene = load(SceneRouterScript.SCREENS["game"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var chat: MatchChat = screen.get("chat")
	assert_not_null(chat, "online matches have chat")
	if chat == null:
		screen.queue_free()
		OnlineService.active_match = false
		return
	assert_true(chat.get_index() < (screen.get("_pause_layer") as Control).get_index(), "the menu stays above the chat")

	# A message from the other player shows on the board and counts as unread.
	OnlineService.call("_handle", {"type": "CHAT", "message": {"id": "m1", "player_id": "p2", "seat": 2, "display_name": "Rival", "text": "Good luck!", "at": "now"}})
	assert_eq(chat.unread, 1, "unread message")
	assert_eq(chat.get("_log").get_child_count(), 2, "welcome note plus the message")
	OnlineService.call("_handle", {"type": "CHAT_HISTORY", "messages": [{"id": "m1", "player_id": "p2", "seat": 2, "display_name": "Rival", "text": "Good luck!"}]})
	assert_eq(chat.get("_log").get_child_count(), 2, "history does not repeat messages already shown")

	chat.open_panel()
	assert_eq(chat.unread, 0, "opening the chat reads the messages")
	assert_true(chat.panel_open, "panel opens")
	screen.call("handle_back")
	assert_false(chat.panel_open, "back closes the chat, not the match")

	var children_before := chat.get_child_count()
	OnlineService.call("_handle", {"type": "EMOTE", "player_id": "p2", "seat": 2, "emote": "laugh"})
	assert_eq(chat.get_child_count(), children_before + 1, "a reaction pops up over the board")

	chat.set_player_muted("p2", true)
	OnlineService.call("_handle", {"type": "CHAT", "message": {"id": "m2", "player_id": "p2", "seat": 2, "display_name": "Rival", "text": "spam", "at": "now"}})
	OnlineService.call("_handle", {"type": "EMOTE", "player_id": "p2", "seat": 2, "emote": "angry"})
	assert_eq(chat.get("_log").get_child_count(), 2, "messages from a muted player are hidden")
	assert_eq(chat.get_child_count(), children_before + 1, "reactions from a muted player are hidden")
	assert_true(chat.voice.muted.has("p2"), "their voice is muted too")

	OnlineService.call("_handle", {"type": "VOICE_STATE", "players": [{"player_id": "p2", "seat": 2, "listening": true, "mic": true}]})
	assert_true(chat.get("_voice_on").has("p2"), "voice status of other players is known")

	# Chat errors are handled by the chat, never by the board's turn flow.
	assert_true(chat.handles_error({"type": "ERROR", "reason": "CHAT_TOO_FAST", "request": "CHAT_SEND"}), "chat errors stay with the chat")
	assert_false(chat.handles_error({"type": "ERROR", "reason": "NOT_YOUR_TURN", "request": "ROLL_REQUEST"}), "game errors go to the board")
	assert_true(chat.available, "chat is available on a current server")

	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.room_snapshot = {}
	OnlineService.local_seat = -1
	OnlineService.player_id = saved_player
	AppState.match_config = null


func test_chat_hides_itself_on_an_older_server() -> void:
	var saved_player := OnlineService.player_id
	OnlineService.player_id = "me"
	var config := MatchConfig.create(ClassicMode.ID, 2)
	config.owner_seat = 0
	AppState.match_config = config
	OnlineService.room_snapshot = _online_room()
	OnlineService.local_seat = 0
	OnlineService.active_match = true
	var screen: Node = (load(SceneRouterScript.SCREENS["game"]) as PackedScene).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var chat: MatchChat = screen.get("chat")
	assert_not_null(chat, "online matches have chat")
	if chat != null:
		# The live server is updated separately from the app; until then it does not
		# answer chat requests, and the chat hides itself instead of sending more.
		chat.set("_probe_pending", true)
		chat.set("_probe_deadline_ms", 1)
		await tree.process_frame
		assert_false(chat.available, "chat turns itself off")
		assert_false((chat.get("_button_row") as Control).visible, "its buttons are hidden")
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.room_snapshot = {}
	OnlineService.local_seat = -1
	OnlineService.player_id = saved_player
	AppState.match_config = null


func test_android_keeps_the_microphone_open_between_matches() -> void:
	# Godot 4.4 cannot reopen a phone's microphone once closed, so on Android the
	# microphone opened for voice chat must survive turning the mic off and leaving the board.
	VoiceChat.keep_mic_open_override = 1
	var first := VoiceChat.new()
	tree.root.add_child(first)
	first.mic = true
	first.call("_open_microphone")
	var mic: AudioStreamPlayer = first.get("_mic_player")
	assert_not_null(mic, "the microphone stream is created")
	if mic != null:
		assert_true(mic.get_parent() == tree.root, "it lives outside the board")
	first.set_mic(false)
	first.queue_free()
	await tree.process_frame
	assert_true(is_instance_valid(mic) and not mic.is_queued_for_deletion(), "turning the mic off and leaving does not close it")
	var second := VoiceChat.new()
	tree.root.add_child(second)
	second.mic = true
	second.call("_open_microphone")
	assert_true(second.get("_mic_player") == mic, "the next match reuses the same microphone")
	second.queue_free()
	await tree.process_frame
	if is_instance_valid(mic):
		mic.queue_free()
	VoiceChat._shared_mic = null
	VoiceChat.keep_mic_open_override = 0
	# Elsewhere (web, desktop) the microphone is closed when the mic is turned off.
	var other := VoiceChat.new()
	tree.root.add_child(other)
	other.mic = true
	other.call("_open_microphone")
	var own: AudioStreamPlayer = other.get("_mic_player")
	assert_true(own != null and own.get_parent() == other, "the microphone belongs to this board")
	other.set_mic(false)
	await tree.process_frame
	assert_false(is_instance_valid(own), "and closes when the mic is turned off")
	other.queue_free()
	await tree.process_frame
	VoiceChat.keep_mic_open_override = -1


func test_quiet_voices_are_sent_and_made_louder() -> void:
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.half_duplex = false
	tree.root.add_child(voice)
	voice.mic = true
	voice.listening = true
	# A voice at arm's length from a phone: about -38 dB.
	voice.feed_microphone(_tone(1.0, AudioServer.get_mix_rate(), 0.014))
	assert_true(sent.size() >= 3, "a quiet voice is still sent (%d pieces)" % sent.size())
	if not sent.is_empty():
		var last := VoiceCodec.decode(Marshalls.base64_to_raw(str(sent.back().data)))
		assert_true(VoiceCodec.rms(last) > 0.02, "and arrives louder than it was spoken (%f)" % VoiceCodec.rms(last))
	voice.queue_free()
	await tree.process_frame


func test_voices_are_heard_by_default_unless_turned_off() -> void:
	var saved := FileAccess.get_file_as_string(MatchChat.PREFS_PATH) if FileAccess.file_exists(MatchChat.PREFS_PATH) else ""
	DirAccess.remove_absolute(MatchChat.PREFS_PATH)
	assert_true(MatchChat.listen_preference(), "voice chat is on for new players")
	var saved_player := OnlineService.player_id
	OnlineService.player_id = "me"
	var config := MatchConfig.create(ClassicMode.ID, 2)
	config.owner_seat = 0
	AppState.match_config = config
	OnlineService.room_snapshot = _online_room()
	OnlineService.local_seat = 0
	OnlineService.active_match = true
	var screen: Node = (load(SceneRouterScript.SCREENS["game"]) as PackedScene).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var chat: MatchChat = screen.get("chat")
	assert_not_null(chat, "online matches have chat")
	if chat != null:
		assert_false(chat.voice.listening, "nothing is turned on before the server answers")
		OnlineService.call("_handle", {"type": "CHAT_HISTORY", "messages": []})
		assert_true(chat.voice.listening, "other players are heard without pressing anything")
		assert_false(chat.voice.mic, "the microphone stays off until the player turns it on")
	screen.queue_free()
	await tree.process_frame
	MatchChat.save_listen_preference(false)
	assert_false(MatchChat.listen_preference(), "turning voice off is remembered")
	screen = (load(SceneRouterScript.SCREENS["game"]) as PackedScene).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	chat = screen.get("chat")
	if chat != null:
		OnlineService.call("_handle", {"type": "CHAT_HISTORY", "messages": []})
		assert_false(chat.voice.listening, "a player who turned voice off is not switched back on")
	screen.queue_free()
	await tree.process_frame
	DirAccess.remove_absolute(MatchChat.PREFS_PATH)
	if not saved.is_empty():
		var f := FileAccess.open(MatchChat.PREFS_PATH, FileAccess.WRITE)
		f.store_string(saved)
	OnlineService.active_match = false
	OnlineService.room_snapshot = {}
	OnlineService.local_seat = -1
	OnlineService.player_id = saved_player
	AppState.match_config = null
