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
	var rate := AudioServer.get_mix_rate()
	# The short pieces of a current server, and the long ones of an older one.
	for server_piece_ms in [80, 0]:
		var voice := VoiceChat.new()
		var sent: Array[Dictionary] = []
		voice.send_request = func(message: Dictionary) -> void: sent.append(message)
		voice.set_server_piece_ms(server_piece_ms)
		var piece_ms: int = server_piece_ms if server_piece_ms > 0 else VoiceChat.OLD_SERVER_PIECE_MS
		tree.root.add_child(voice)
		voice.mic = true
		voice.listening = true
		var piece := piece_ms / 1000.0
		voice.feed_microphone(_tone(piece * 8, rate, 0.0))
		assert_eq(sent.size(), 0, "silence is not sent")
		voice.feed_microphone(_tone(piece * 4, rate, 0.3))
		var talking := sent.size()
		var lead_in := ceili(float(VoiceChat.LEAD_IN_MS) / piece_ms)
		assert_true(absi(talking - 4 - lead_in) <= 1, "speech is sent with the moment before it (%d pieces)" % talking)
		assert_true(voice.is_speaking("me"), "the player shows as talking")
		for message in sent:
			assert_eq(str(message.type), "VOICE_DATA", "voice frames")
			assert_eq(VoiceCodec.decode(Marshalls.base64_to_raw(str(message.data))).size(), VoiceCodec.RATE * piece_ms / 1000, "piece length")
		voice.feed_microphone(_tone(2.0, rate, 0.0))
		var tail := (sent.size() - talking) * piece_ms
		assert_true(tail >= VoiceChat.HANGOVER_MS and tail <= VoiceChat.HANGOVER_MS + piece_ms * 2, "a short tail after the voice stops, then nothing (%d ms)" % tail)
		assert_false(voice.is_speaking("me"), "no longer talking")
		var seqs := sent.map(func(m: Dictionary) -> int: return int(m.seq))
		for k in range(1, seqs.size()):
			assert_eq(seqs[k], seqs[k - 1] + 1, "frames are numbered in order")
		voice.queue_free()
		await tree.process_frame


func test_quiet_voices_are_sent_and_made_louder_but_room_noise_is_not() -> void:
	var rate := AudioServer.get_mix_rate()
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.set_server_piece_ms(80)
	tree.root.add_child(voice)
	voice.mic = true
	voice.feed_microphone(_tone(3.0, rate, 0.004))
	assert_eq(sent.size(), 0, "a quiet hum is not sent")
	voice.feed_microphone(_tone(1.0, rate, 0.015))
	assert_true(sent.size() > 8, "a phone that records quietly is still heard")
	var last := VoiceCodec.decode(Marshalls.base64_to_raw(str(sent.back().data)))
	assert_true(VoiceCodec.rms(last) > 0.015 / sqrt(2.0) * 3.0, "and is made louder (%f)" % VoiceCodec.rms(last))
	voice.queue_free()
	await tree.process_frame


func _voice_message(seconds: float, amplitude: float, seq: int = 1) -> Dictionary:
	var samples := PackedFloat32Array()
	for f in _tone(seconds, 16000.0, amplitude):
		samples.append(f.x)
	return {"type": "VOICE_DATA", "player_id": "p2", "seat": 1, "seq": seq, "data": Marshalls.raw_to_base64(VoiceCodec.encode(samples))}


func test_both_players_can_talk_at_once_without_echo() -> void:
	var rate := AudioServer.get_mix_rate()
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.set_server_piece_ms(80)
	voice.echo_guard = true
	tree.root.add_child(voice)
	voice.mic = true
	voice.listening = true
	voice.receive(_voice_message(0.25, 0.3))
	voice.feed_microphone(_tone(2.0, rate, 0.06))
	assert_eq(sent.size(), 0, "the loudspeaker's echo is not sent back")
	voice.feed_microphone(_tone(0.5, rate, 0.4))
	assert_true(sent.size() >= 4, "talking over someone is sent (%d pieces)" % sent.size())
	voice.queue_free()
	await tree.process_frame


func test_a_late_voice_catches_up() -> void:
	var voice := VoiceChat.new()
	tree.root.add_child(voice)
	voice.listening = true
	# A network hiccup delivers three seconds of talking at once.
	for i in 38:
		voice.receive(_voice_message(0.08, 0.3, i + 1))
	var entry: Dictionary = voice.get("_speakers")["p2"]
	var behind := int(entry.until_ms) - Time.get_ticks_msec()
	assert_true(behind > 0 and behind <= VoiceChat.MAX_BEHIND_MS + 80, "the voice stays live (%d ms behind)" % behind)
	voice.queue_free()
	await tree.process_frame


func test_the_android_microphone_is_not_closed_where_it_cannot_reopen() -> void:
	assert_true(VoiceMic.must_stay_open("Android", {"major": 4, "minor": 4}), "Godot 4.4 cannot start it twice")
	assert_true(VoiceMic.must_stay_open("Android", {"major": 4, "minor": 5}), "nor can 4.5")
	assert_false(VoiceMic.must_stay_open("Android", {"major": 4, "minor": 6}), "4.6 can")
	assert_false(VoiceMic.must_stay_open("Web", {"major": 4, "minor": 4}), "browsers can")
	assert_true(VoiceMic.shared(tree) == VoiceMic.shared(tree), "one microphone for every match")


func test_a_refused_browser_microphone_is_explained() -> void:
	for fine in ["", "idle", "asking", "on", "AbortError"]:
		assert_eq(VoiceMic.web_problem(fine), "", "%s is no problem" % fine)
	for bad in ["NotAllowedError", "NotFoundError", "NotReadableError", "unsupported", "Other"]:
		assert_false(VoiceMic.web_problem(bad).is_empty(), "%s is explained" % bad)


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

	# Voices are heard without tapping anything, as soon as the server is known to have chat.
	assert_true(chat.voice.listening, "voice chat is heard from the start")
	assert_false(chat.voice.mic, "the microphone stays off until the player turns it on")
	assert_eq(chat.voice.piece_samples(), 4000, "long pieces for a server that does not say")
	OnlineService.call("_handle", {"type": "CHAT_HISTORY", "messages": [], "voice": {"piece_ms": 80}})
	assert_eq(chat.voice.piece_samples(), 1280, "short, live pieces for a current server")
	chat.call("_toggle_listening")
	OnlineService.call("_handle", {"type": "CHAT_HISTORY", "messages": [], "voice": {"piece_ms": 80}})
	assert_false(chat.voice.listening, "turned off stays off")
	MatchChat.hear_voices = true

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


## The biggest change of slope in a sound: high where it clicks.
func _sharpest(samples: PackedFloat32Array, from: int, to: int) -> float:
	var worst := 0.0
	for i in range(from + 2, to):
		worst = maxf(worst, absf(samples[i] - 2.0 * samples[i - 1] + samples[i - 2]))
	return worst


func _talk(voice: VoiceChat, sent: Array[Dictionary]) -> void:
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.set_server_piece_ms(80)
	tree.root.add_child(voice)
	voice.mic = true
	voice.listening = true


func test_pieces_of_a_voice_join_without_clicks() -> void:
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.echo_guard = false
	_talk(voice, sent)
	voice.feed_microphone(_tone(3.0, AudioServer.get_mix_rate(), 0.17))
	var heard := PackedFloat32Array()
	for message in sent:
		heard.append_array(VoiceCodec.decode(Marshalls.base64_to_raw(str(message.data))))
	var piece := voice.piece_samples()
	var inside := 0.0
	var joins := 0.0
	for k in range(12, sent.size() - 1):
		inside = maxf(inside, _sharpest(heard, k * piece + 200, k * piece + piece - 200))
		joins = maxf(joins, _sharpest(heard, k * piece - 10, k * piece + 30))
	assert_true(joins <= inside * 1.5, "joins are as smooth as the rest (%f, %f)" % [joins, inside])
	voice.queue_free()
	await tree.process_frame


func test_a_burst_fades_in_and_out_and_has_its_own_number() -> void:
	var rate := AudioServer.get_mix_rate()
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	_talk(voice, sent)
	voice.feed_microphone(_tone(0.5, rate, 0.3))
	voice.feed_microphone(_tone(2.0, rate, 0.0))
	var first := sent.size()
	var start := VoiceCodec.decode(Marshalls.base64_to_raw(str(sent[0].data)))
	assert_true(absf(start[0]) < 0.01, "starts from silence")
	voice.feed_microphone(_tone(0.5, rate, 0.3))
	assert_true(int(sent[first].seq) > int(sent[first - 1].seq) + 1, "listeners can tell a new burst from a late piece")
	voice.queue_free()
	await tree.process_frame


func test_talking_over_someone_is_not_cut_to_bits() -> void:
	var rate := AudioServer.get_mix_rate()
	var voice := VoiceChat.new()
	var sent: Array[Dictionary] = []
	voice.echo_guard = true
	_talk(voice, sent)
	voice.receive(_voice_message(0.25, 0.3))
	voice.feed_microphone(_tone(1.0, rate, 0.06))
	assert_eq(sent.size(), 0, "echo alone stays out")
	voice.feed_microphone(_tone(0.24, rate, 0.4))
	var before := sent.size()
	assert_true(before > 0, "a clearly louder voice goes through")
	# Speech is never even: its soft syllables are not much louder than the echo.
	for i in 5:
		voice.feed_microphone(_tone(0.16, rate, 0.07))
		voice.feed_microphone(_tone(0.16, rate, 0.4))
	assert_true(sent.size() - before >= 18, "soft syllables are sent too (%d of 20)" % (sent.size() - before))
	voice.queue_free()
	await tree.process_frame


func test_leaving_out_a_wave_is_not_heard() -> void:
	var samples := PackedFloat32Array()
	for f in _tone(0.08, 16000.0, 0.3):
		samples.append(f.x)
	var shorter := VoiceChat.shorten(samples)
	var cut := samples.size() - shorter.size()
	assert_true(cut >= 80 and cut <= 240, "a few milliseconds shorter (%d samples)" % cut)
	assert_eq(shorter[0], samples[0], "follows on from the piece before")
	assert_true(_sharpest(shorter, 0, shorter.size()) <= _sharpest(samples, 0, samples.size()) * 1.5, "no click at the cut")


func test_a_late_piece_makes_the_app_wait_longer_next_time() -> void:
	var voice := VoiceChat.new()
	tree.root.add_child(voice)
	voice.listening = true
	voice.receive(_voice_message(0.08, 0.3, 5))
	var entry: Dictionary = voice.get("_speakers")["p2"]
	assert_eq(float(entry.pad_ms), VoiceChat.MIN_PAD_MS, "a short wait to begin with")
	await tree.create_timer(0.45).timeout
	voice.receive(_voice_message(0.08, 0.3, 6))
	assert_true(float(entry.pad_ms) > VoiceChat.MIN_PAD_MS, "the next piece came late: wait longer")
	voice.queue_free()
	await tree.process_frame


## Browsers lose the game's own sounds when buses are added while the game runs.
func test_voice_buses_are_there_from_the_start() -> void:
	var layout: AudioBusLayout = load(ProjectSettings.get_setting("audio/buses/default_bus_layout"))
	assert_not_null(layout, "the project has a bus layout")
	var before := AudioServer.bus_count
	var mic := VoiceMic.ensure_bus()
	var voices := AudioServer.get_bus_index(VoiceChat._speaker_bus())
	assert_eq(AudioServer.bus_count, before, "no bus was added")
	assert_eq(AudioServer.get_bus_effect_count(mic), 3, "microphone filters and recorder")
	assert_eq(AudioServer.get_bus_effect_count(voices), 1, "limiter for the voices")
	assert_true(AudioServer.is_bus_mute(mic), "the microphone is never played back")
	assert_false(AudioServer.is_bus_mute(voices), "voices are heard")


func test_the_microphone_takes_out_rumble_and_hiss() -> void:
	var bus := VoiceMic.ensure_bus()
	var last := AudioServer.get_bus_effect_count(bus) - 1
	assert_true(AudioServer.get_bus_effect(bus, 0) is AudioEffectHighPassFilter)
	assert_true(AudioServer.get_bus_effect(bus, 1) is AudioEffectLowPassFilter)
	assert_true(AudioServer.get_bus_effect(bus, last) is AudioEffectCapture, "the sound is taken after the filters")


## In the browser the sound is made between two frames of the game. With Godot's own
## 50 ms in reserve, one slow frame already cut holes in voices and in the microphone.
func test_the_web_version_keeps_enough_sound_in_reserve() -> void:
	assert_true(int(ProjectSettings.get_setting("audio/driver/output_latency.web", 0)) >= 100, "at least 100 ms for browsers")
	assert_true(int(ProjectSettings.get_setting("audio/driver/output_latency", 15)) <= 20, "phones keep the short delay")


## Stands in for the phone's or browser's own voice sound.
class FakeDevice:
	extends VoiceDevice
	var state := "idle"
	var echo_free := true
	var recorded := PackedFloat32Array()
	var played: Dictionary = {}

	func start_mic() -> void: state = "on"
	func stop_mic() -> void: state = "idle"
	func mic_state() -> String: return state
	func cancels_echo() -> bool: return echo_free
	func skip_recorded() -> void: recorded.clear()
	func stop(id: String) -> void: played.erase(id)
	func waiting_ms(id: String) -> float: return played.get(id, PackedFloat32Array()).size() * 1000.0 / VoiceCodec.RATE
	func read() -> PackedFloat32Array:
		var out := recorded
		recorded = PackedFloat32Array()
		return out
	func play(id: String, samples: PackedFloat32Array) -> void:
		var all: PackedFloat32Array = played.get(id, PackedFloat32Array())
		all.append_array(samples)
		played[id] = all


func _voice_with_device(sent: Array[Dictionary]) -> VoiceChat:
	var voice := VoiceChat.new()
	voice.device = FakeDevice.new()
	voice.send_request = func(message: Dictionary) -> void: sent.append(message)
	voice.set_server_piece_ms(80)
	tree.root.add_child(voice)
	return voice


func _mono(seconds: float, amplitude: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for f in _tone(seconds, VoiceCodec.RATE, amplitude, 300.0):
		out.append(f.x)
	return out


func test_the_devices_own_voice_sound_is_used_where_there_is_one() -> void:
	var sent: Array[Dictionary] = []
	var voice := _voice_with_device(sent)
	var device: FakeDevice = voice.device
	voice.set_mic(true)
	assert_eq(device.state, "on", "the device records")
	device.recorded = _mono(0.4, 0.2)
	voice._process(0.0)
	var pieces := sent.filter(func(m: Dictionary) -> bool: return m.type == "VOICE_DATA")
	assert_eq(pieces.size(), 5, "everything it recorded is sent")
	for piece in pieces:
		var message: Dictionary = piece.duplicate()
		message["player_id"] = "p2"
		voice.receive(message)
	assert_true(voice.is_speaking("p2"), "a voice shows as talking while the device plays it")
	assert_true(absf(device.waiting_ms("p2") - 400.0 - VoiceChat.MIN_PAD_MS) < 20.0, "played one after the other, after a short wait")
	voice.set_muted("p2", true)
	assert_false(device.played.has("p2"), "muting stops it in the device")
	voice.set_mic(false)
	assert_eq(device.state, "idle", "the microphone is let go")
	voice.queue_free()
	await tree.process_frame


func test_a_device_microphone_that_fails_is_explained() -> void:
	var sent: Array[Dictionary] = []
	var voice := _voice_with_device(sent)
	var reasons: Array[String] = []
	voice.mic_unavailable.connect(func(reason: String) -> void: reasons.append(reason))
	voice.set_mic(true)
	voice.device.state = "asking"
	voice._process(0.0)
	assert_true(voice.mic, "waits for the answer")
	voice.device.state = "NotAllowedError"
	voice._process(0.0)
	assert_false(voice.mic, "the mic goes off")
	assert_eq(reasons.size(), 1, "and the player is told why, once")
	voice.queue_free()
	await tree.process_frame


func test_talking_at_once_works_where_the_device_takes_out_the_echo() -> void:
	for echo_free in [true, false]:
		var sent: Array[Dictionary] = []
		var voice := _voice_with_device(sent)
		voice.echo_guard = true
		voice.device.echo_free = echo_free
		voice.set_listening(true)
		voice.receive({"type": "VOICE_DATA", "player_id": "p2", "seq": 1, "data": Marshalls.raw_to_base64(VoiceCodec.encode(_mono(0.25, 0.2)))})
		voice.set_mic(true)
		voice.feed_voice(_mono(0.16, 0.15))
		var talked := sent.any(func(m: Dictionary) -> bool: return m.type == "VOICE_DATA")
		assert_eq(talked, echo_free, "a voice as loud as the others is sent only when it can't be their echo")
		voice.queue_free()
		await tree.process_frame
