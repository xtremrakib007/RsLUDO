class_name VoiceChat
extends Node
## Voice chat for an online match. Microphone audio is captured on a muted bus,
## turned into 16 kHz ADPCM (VoiceCodec) and sent to the game server in quarter
## second pieces, only while the player is actually talking. Other players'
## voices play through one AudioStreamGenerator each.
##
## The microphone is opened only when the player turns their mic on; on Android
## that is when the app asks for the microphone permission.

signal state_changed(listening: bool, mic: bool)
## The microphone could not be used (permission refused).
signal mic_unavailable(reason: String)
## Someone started or stopped talking (player id; the local player is "me").
signal speaking_changed(player_id: String, speaking: bool)

const MIC_BUS := "RsVoiceMic"
const FRAME_SAMPLES := 4000 # 0.25 s at 16 kHz
## Below this loudness a piece counts as silence and is not sent. Phone microphones
## pick up a voice at arm's length quite quietly, so this is kept low.
const VOICE_THRESHOLD := 0.007
## Quiet voices are made louder before sending, up to this many times.
const MAX_GAIN := 4.0
const TARGET_RMS := 0.12
## Pieces still sent after the voice drops below the threshold, so words are not cut.
const HANGOVER_FRAMES := 3
## Silence put in front of each new burst of someone's voice, to absorb network jitter.
const JITTER_PAD_SEC := 0.15
const ANDROID_MIC := "android.permission.RECORD_AUDIO"

## Sends one request to the server (a Dictionary). Set by the owner.
var send_request: Callable
var listening := false
var mic := false
## player id -> true for players this player muted.
var muted: Dictionary = {}

var _mic_player: AudioStreamPlayer
var _capture: AudioEffectCapture
var _downsampler: VoiceCodec.Downsampler
var _pending := PackedFloat32Array()
var _previous := PackedFloat32Array()
var _hangover := 0
var _seq := 0
var _local_speaking := false
var _waiting_permission := false
var _gain := 1.0
## Ticks (ms) after which to check that the microphone really started; -1 when not waiting.
var _mic_check_ms := -1
## player id -> { "player": AudioStreamPlayer, "playback": AudioStreamGeneratorPlayback, "until_ms": int }
var _speakers: Dictionary = {}
## Phones play voices through the loudspeaker without echo cancellation, so while
## someone else is heard the microphone is not sent (no echo loop). Browsers
## cancel echo themselves.
var half_duplex := not OS.has_feature("web")


## Android: the microphone, once opened, stays open for the rest of the app session.
## Godot 4.4 cannot reopen a phone's microphone after closing it: its OpenSL driver
## keeps the old recorder on input_stop(), so the next input_start() fails with
## ERR_ALREADY_IN_USE and the microphone is silent until the app restarts. That made
## voice chat go quiet after the first time a player turned their mic off or left a
## match. So on Android turning the mic off only stops sending.
static var _shared_mic: AudioStreamPlayer
## Tests: 1 or 0 overrides whether the microphone is kept open (-1: Android only).
static var keep_mic_open_override := -1


static func keeps_mic_open() -> bool:
	if keep_mic_open_override >= 0:
		return keep_mic_open_override == 1
	return OS.get_name() == "Android"


## Voice streams of players that just stopped, kept for a moment (see _retire_player).
static var _retired_streams: Array[Dictionary] = []
const RETIRE_MS := 1000


func _exit_tree() -> void:
	_stop_mic()
	for id in _speakers:
		var entry: Dictionary = _speakers[id]
		_retire_player(entry.player)
	_speakers.clear()


## Stops and frees a voice player without freeing its generator under the audio thread.
## Godot 4.4 frees an AudioStreamGenerator as soon as its player goes, while the audio
## thread may still mix the playback for a moment; the playback then reads freed memory
## and can spin forever, which freezes sound and stops the game from closing. Stopping
## first and holding the stream a little longer lets the audio thread let go of it.
static func _retire_player(player: Variant) -> void:
	var now := Time.get_ticks_msec()
	_retired_streams = _retired_streams.filter(func(r: Dictionary) -> bool: return now < int(r.until_ms))
	if not is_instance_valid(player):
		return
	var audio := player as AudioStreamPlayer
	if audio.stream != null:
		_retired_streams.append({"stream": audio.stream, "until_ms": now + RETIRE_MS})
	audio.stop()
	audio.queue_free()


# --- Controls --------------------------------------------------------------

## Hear other players (no microphone needed).
func set_listening(value: bool) -> void:
	if value == listening and (value or not mic):
		return
	listening = value
	if not value:
		mic = false
		_stop_mic()
		_clear_speakers()
	_announce()


## Send this player's voice. Turning the mic on also turns listening on.
func set_mic(value: bool) -> void:
	if value == mic:
		return
	if value:
		listening = true
		mic = true
		_start_mic()
	else:
		mic = false
		_stop_mic()
	_announce()


func set_muted(player_id: String, value: bool) -> void:
	if value:
		muted[player_id] = true
		if _speakers.has(player_id):
			var entry: Dictionary = _speakers[player_id]
			entry.player.stop()
			entry.until_ms = 0
			speaking_changed.emit(player_id, false)
	else:
		muted.erase(player_id)


func is_speaking(player_id: String) -> bool:
	if player_id == "me":
		return _local_speaking
	return _speakers.has(player_id) and Time.get_ticks_msec() < int(_speakers[player_id].until_ms)


func _announce() -> void:
	if send_request.is_valid():
		send_request.call({"type": "VOICE_STATE", "listening": listening, "mic": mic})
	state_changed.emit(listening, mic)


# --- Microphone ------------------------------------------------------------

func _start_mic() -> void:
	if OS.get_name() == "Android" and not OS.get_granted_permissions().has(ANDROID_MIC):
		var tree := get_tree()
		if tree != null and not tree.on_request_permissions_result.is_connected(_on_permission_result):
			tree.on_request_permissions_result.connect(_on_permission_result)
		_waiting_permission = true
		if not OS.request_permission("RECORD_AUDIO"):
			return # The system dialog is open; continues in _on_permission_result.
		_waiting_permission = false
	_open_microphone()


func _on_permission_result(permission: String, granted: bool) -> void:
	if not _waiting_permission or not permission.ends_with("RECORD_AUDIO"):
		return
	_waiting_permission = false
	if granted and mic:
		_open_microphone()
	elif not granted:
		mic = false
		_announce()
		mic_unavailable.emit("Allow the microphone for RS Ludo in your phone's settings to talk.")


func _open_microphone() -> void:
	if _mic_player != null:
		return
	if not ProjectSettings.get_setting("audio/driver/enable_input", false):
		mic_unavailable.emit("Voice input is not available in this build.")
		return
	var bus := _ensure_mic_bus()
	_capture = AudioServer.get_bus_effect(bus, 0) as AudioEffectCapture
	_capture.clear_buffer()
	_downsampler = VoiceCodec.Downsampler.new(AudioServer.get_mix_rate(), VoiceCodec.RATE)
	_pending = PackedFloat32Array()
	_previous = PackedFloat32Array()
	_hangover = 0
	_gain = 1.0
	_mic_check_ms = Time.get_ticks_msec() + 1500
	if keeps_mic_open() and is_instance_valid(_shared_mic) and not _shared_mic.is_queued_for_deletion():
		_mic_player = _shared_mic
		if not _mic_player.playing:
			_mic_player.play()
		return
	_mic_player = AudioStreamPlayer.new()
	_mic_player.name = "VoiceMicrophone"
	_mic_player.stream = AudioStreamMicrophone.new()
	_mic_player.bus = MIC_BUS
	if keeps_mic_open():
		# Outside the board, so leaving a match does not close it.
		_shared_mic = _mic_player
		get_tree().root.add_child(_mic_player)
	else:
		add_child(_mic_player)
	_mic_player.play()


func _stop_mic() -> void:
	_waiting_permission = false
	_mic_check_ms = -1
	if _mic_player != null and _mic_player != _shared_mic:
		_mic_player.stop()
		_mic_player.queue_free()
	_mic_player = null
	_capture = null
	_set_local_speaking(false)


## A muted bus with a capture effect: the microphone is recorded, never played back.
static func _ensure_mic_bus() -> int:
	var bus := AudioServer.get_bus_index(MIC_BUS)
	if bus < 0:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, MIC_BUS)
		var capture := AudioEffectCapture.new()
		capture.buffer_length = 0.5
		AudioServer.add_bus_effect(bus, capture, 0)
	AudioServer.set_bus_mute(bus, true)
	return bus


func _process(_delta: float) -> void:
	if _mic_check_ms >= 0 and Time.get_ticks_msec() >= _mic_check_ms:
		_mic_check_ms = -1
		# The microphone stream stops at once when the system would not open the microphone.
		if mic and _mic_player != null and not _mic_player.playing:
			mic_unavailable.emit("The microphone could not start. Close RS Ludo fully and open it again to talk.")
	if _capture != null and mic:
		var available := _capture.get_frames_available()
		if available > 0:
			feed_microphone(_capture.get_buffer(available))
	for id in _speakers:
		var entry: Dictionary = _speakers[id]
		var speaking := Time.get_ticks_msec() < int(entry.until_ms)
		if bool(entry.get("speaking", false)) != speaking:
			entry["speaking"] = speaking
			speaking_changed.emit(id, speaking)


## Microphone audio (stereo frames at the mix rate). Public so tests can feed it.
func feed_microphone(frames: PackedVector2Array) -> void:
	if _downsampler == null:
		_downsampler = VoiceCodec.Downsampler.new(AudioServer.get_mix_rate(), VoiceCodec.RATE)
	_pending.append_array(_downsampler.push(frames))
	while _pending.size() >= FRAME_SAMPLES:
		var piece := _pending.slice(0, FRAME_SAMPLES)
		_pending = _pending.slice(FRAME_SAMPLES)
		_handle_piece(piece)


func _handle_piece(piece: PackedFloat32Array) -> void:
	if half_duplex and _anyone_speaking():
		_hangover = 0
		_previous = PackedFloat32Array()
		_set_local_speaking(false)
		return
	var loud := VoiceCodec.rms(piece) >= VOICE_THRESHOLD
	if loud:
		# Start of a burst: send the quiet piece before it too, so the first word is whole.
		if _hangover == 0 and not _previous.is_empty():
			_send_piece(_previous)
		_hangover = HANGOVER_FRAMES
		_update_gain(piece)
		_send_piece(piece)
	elif _hangover > 0:
		_hangover -= 1
		_send_piece(piece)
	_set_local_speaking(_hangover > 0)
	_previous = piece if _hangover == 0 else PackedFloat32Array()


## Follows the voice's loudness so quiet speakers come through clearly.
func _update_gain(piece: PackedFloat32Array) -> void:
	var level := VoiceCodec.rms(piece)
	var wanted := clampf(TARGET_RMS / maxf(level, 0.0001), 1.0, MAX_GAIN)
	_gain = lerpf(_gain, wanted, 0.5)


func _send_piece(piece: PackedFloat32Array) -> void:
	if not send_request.is_valid():
		return
	if _gain > 1.001:
		piece = piece.duplicate()
		for i in piece.size():
			piece[i] = clampf(piece[i] * _gain, -1.0, 1.0)
	_seq += 1
	send_request.call({"type": "VOICE_DATA", "seq": _seq, "data": Marshalls.raw_to_base64(VoiceCodec.encode(piece))})


func _set_local_speaking(value: bool) -> void:
	if value != _local_speaking:
		_local_speaking = value
		speaking_changed.emit("me", value)


func _anyone_speaking() -> bool:
	var now := Time.get_ticks_msec()
	for id in _speakers:
		if now < int(_speakers[id].until_ms) + 200:
			return true
	return false


# --- Other players ---------------------------------------------------------

## Handles a VOICE_DATA message from the server.
func receive(message: Dictionary) -> void:
	var id := str(message.get("player_id", ""))
	if not listening or id.is_empty() or muted.has(id):
		return
	var samples := VoiceCodec.decode(Marshalls.base64_to_raw(str(message.get("data", ""))))
	if samples.is_empty():
		return
	var entry := _speaker(id)
	var playback: AudioStreamGeneratorPlayback = entry.playback
	var now := Time.get_ticks_msec()
	var frames := PackedVector2Array()
	if now >= int(entry.until_ms):
		# A new burst: a little silence first, so late pieces do not cause gaps.
		var pad := int(JITTER_PAD_SEC * VoiceCodec.RATE)
		frames.resize(pad)
		entry.until_ms = now + int(JITTER_PAD_SEC * 1000.0)
	var start := frames.size()
	frames.resize(start + samples.size())
	for i in samples.size():
		frames[start + i] = Vector2(samples[i], samples[i])
	if playback != null:
		var room := playback.get_frames_available()
		if frames.size() > room:
			frames = frames.slice(frames.size() - room) # Far behind: drop the oldest audio.
		playback.push_buffer(frames)
	entry.until_ms = int(entry.until_ms) + int(samples.size() * 1000.0 / VoiceCodec.RATE)


func _speaker(id: String) -> Dictionary:
	if _speakers.has(id):
		var known: Dictionary = _speakers[id]
		if not known.player.playing:
			known.player.play()
			known.playback = known.player.get_stream_playback()
		return known
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = VoiceCodec.RATE
	generator.buffer_length = 1.5
	var player := AudioStreamPlayer.new()
	player.stream = generator
	add_child(player)
	player.play()
	var entry := {"player": player, "playback": player.get_stream_playback(), "until_ms": 0, "speaking": false}
	_speakers[id] = entry
	return entry


## Players whose voice is currently set up for playback.
func speaker_ids() -> Array:
	return _speakers.keys()


## A player left the match or turned voice off.
func forget_speaker(id: String) -> void:
	if not _speakers.has(id):
		return
	var entry: Dictionary = _speakers[id]
	_retire_player(entry.player)
	_speakers.erase(id)
	speaking_changed.emit(id, false)


func _clear_speakers() -> void:
	for id in _speakers.keys():
		forget_speaker(id)
