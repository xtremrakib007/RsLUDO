class_name VoiceChat
extends Node
## Voice chat for an online match, live like a phone call. Microphone audio
## (VoiceMic) is turned into 16 kHz ADPCM (VoiceCodec) and sent to the game server
## in short pieces, only while the player is actually talking. Other players'
## voices play through one AudioStreamGenerator each.
##
## The microphone is opened only when the player turns their mic on; on Android
## that is when the app asks for the microphone permission.

signal state_changed(listening: bool, mic: bool)
## The microphone could not be used (permission refused).
signal mic_unavailable(reason: String)
## Someone started or stopped talking (player id; the local player is "me").
signal speaking_changed(player_id: String, speaking: bool)

## Length of one piece. Short pieces keep the delay low.
const PIECE_MS := 80
## Servers from before live voice accept only a few pieces a second.
const OLD_SERVER_PIECE_MS := 250
## Loudness a piece needs to count as talking: this much above the room's own noise,
## and never below the minimum. Phones differ a lot in how loud they record.
const MIN_VOICE := 0.004
const VOICE_OVER_NOISE := 2.5
const MAX_NOISE := 0.02
## Sound still sent after the voice drops below the threshold, so words are not cut.
const HANGOVER_MS := 600
## Sound sent from just before the voice was noticed, so the first word is whole.
const LEAD_IN_MS := 160
## Quiet voices are made louder, up to this much, toward this loudness.
const MAX_GAIN := 6.0
const TARGET_VOICE := 0.12
## Silence put in front of each new burst of someone's voice, to absorb network jitter.
const JITTER_PAD_SEC := 0.12
## A voice further behind than this (after a network hiccup) catches up: first by
## leaving out its pauses, then by leaving out anything.
const BEHIND_MS := 300
const MAX_BEHIND_MS := 550
## How much louder than the expected echo of the loudspeaker the player must be.
const VOICE_OVER_ECHO := 2.5
## The echo of a voice can still be heard this long after it was played.
const ECHO_TAIL_MS := 400
const ANDROID_MIC := "android.permission.RECORD_AUDIO"

## Sends one request to the server (a Dictionary). Set by the owner.
var send_request: Callable
var listening := false
var mic := false
## player id -> true for players this player muted.
var muted: Dictionary = {}

var _mic_input: VoiceMic
var _downsampler: VoiceCodec.Downsampler
var _piece_ms := OLD_SERVER_PIECE_MS
var _pending := PackedFloat32Array()
var _lead_in: Array[PackedFloat32Array] = []
var _hangover := 0
var _noise := MIN_VOICE / VOICE_OVER_NOISE
var _gain := 1.0
## Loudness of the echo in the microphone compared with the voices played (learned).
var _echo_ratio := 1.0
var _seq := 0
var _local_speaking := false
var _waiting_permission := false
## player id -> { "player": AudioStreamPlayer, "playback": AudioStreamGeneratorPlayback, "until_ms": int, "levels": Array of [until ms, loudness] }
var _speakers: Dictionary = {}
## Phones play voices through the loudspeaker without echo cancellation, so while
## someone else is heard the microphone is only sent when the player is clearly
## louder than that echo. Everybody can talk at once and nobody hears themselves.
## Browsers cancel echo themselves.
var echo_guard := not OS.has_feature("web")


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Voice streams of players that just stopped, kept for a moment (see _retire_player).
static var _retired_streams: Array[Dictionary] = []
const RETIRE_MS := 1000


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		# Sound from before the app went to the background is no longer live.
		_pending = PackedFloat32Array()
		if _mic_input != null:
			_mic_input.skip_recorded()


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

## The shortest piece the server takes, in milliseconds (0: a server that does not say).
func set_server_piece_ms(value: int) -> void:
	_piece_ms = clampi(value, PIECE_MS, OLD_SERVER_PIECE_MS) if value > 0 else OLD_SERVER_PIECE_MS


func piece_samples() -> int:
	return VoiceCodec.RATE * _piece_ms / 1000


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
			entry.levels.clear()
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
	_downsampler = null
	_pending = PackedFloat32Array()
	_lead_in.clear()
	_hangover = 0
	if _mic_input == null:
		_mic_input = VoiceMic.shared(get_tree())
		_mic_input.failed.connect(_on_mic_failed)
	_mic_input.open()


func _on_mic_failed(reason: String) -> void:
	set_mic(false)
	mic_unavailable.emit(reason)


func _stop_mic() -> void:
	_waiting_permission = false
	if _mic_input != null:
		_mic_input.failed.disconnect(_on_mic_failed)
		_mic_input.close()
		_mic_input = null
	_set_local_speaking(false)


func _process(_delta: float) -> void:
	if _mic_input != null and mic:
		var recorded := _mic_input.read()
		if not recorded.is_empty():
			feed_microphone(recorded)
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
	var size := piece_samples()
	while _pending.size() >= size:
		var piece := _pending.slice(0, size)
		_pending = _pending.slice(size)
		_handle_piece(piece)


func _handle_piece(piece: PackedFloat32Array) -> void:
	var level := VoiceCodec.rms(piece)
	var talking := level >= maxf(MIN_VOICE, _noise * VOICE_OVER_NOISE)
	# The noise level follows quiet moments at once and loud ones very slowly.
	_noise = clampf(minf(level, _noise * 1.01), MIN_VOICE / VOICE_OVER_NOISE, MAX_NOISE)
	if echo_guard:
		var played := _played_level()
		if played > 0.0 and _is_echo(level, played):
			_hangover = 0
			_lead_in.clear()
			_set_local_speaking(false)
			return
	if talking:
		# Start of a burst: send the quiet moment before it too, so the first word is whole.
		if _hangover == 0:
			for earlier in _lead_in:
				_send_piece(earlier)
			_lead_in.clear()
		_hangover = ceili(float(HANGOVER_MS) / _piece_ms)
		_send_piece(_amplify(piece, level))
	elif _hangover > 0:
		_hangover -= 1
		_send_piece(_amplify(piece, 0.0))
	else:
		_lead_in.append(piece)
		if _lead_in.size() > ceili(float(LEAD_IN_MS) / _piece_ms):
			_lead_in.pop_front()
	_set_local_speaking(_hangover > 0)


## True when the microphone most likely hears only the loudspeaker. Learns how loud
## the echo is: with headphones it soon expects none, and never blocks the player.
func _is_echo(level: float, played: float) -> bool:
	var ratio := level / played
	var echo := ratio < _echo_ratio * VOICE_OVER_ECHO
	_echo_ratio = clampf(lerpf(_echo_ratio, ratio, 0.15 if echo else 0.01), 0.005, 4.0)
	return echo


## Makes a quiet voice louder. `level` 0 keeps the current gain (pauses).
func _amplify(piece: PackedFloat32Array, level: float) -> PackedFloat32Array:
	var from := _gain
	if level > 0.0:
		_gain = lerpf(_gain, clampf(TARGET_VOICE / level, 1.0, MAX_GAIN), 0.25)
	if is_equal_approx(from, 1.0) and is_equal_approx(_gain, 1.0):
		return piece
	var out := PackedFloat32Array()
	out.resize(piece.size())
	for i in piece.size():
		out[i] = clampf(piece[i] * lerpf(from, _gain, float(i) / piece.size()), -1.0, 1.0)
	return out


func _send_piece(piece: PackedFloat32Array) -> void:
	if not send_request.is_valid():
		return
	_seq += 1
	send_request.call({"type": "VOICE_DATA", "seq": _seq, "data": Marshalls.raw_to_base64(VoiceCodec.encode(piece))})


func _set_local_speaking(value: bool) -> void:
	if value != _local_speaking:
		_local_speaking = value
		speaking_changed.emit("me", value)


## Loudest voice played just now (0: nobody was heard).
func _played_level() -> float:
	var now := Time.get_ticks_msec()
	var loudest := 0.0
	for id in _speakers:
		var levels: Array = _speakers[id].levels
		while not levels.is_empty() and now > int(levels[0][0]) + ECHO_TAIL_MS:
			levels.pop_front()
		for item in levels:
			loudest = maxf(loudest, item[1])
	return loudest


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
	var level := VoiceCodec.rms(samples)
	var behind := int(entry.until_ms) - now
	if behind > MAX_BEHIND_MS or (behind > BEHIND_MS and level < MIN_VOICE):
		return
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
	entry.levels.append([int(entry.until_ms), level])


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
	player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(player)
	player.play()
	var entry := {"player": player, "playback": player.get_stream_playback(), "until_ms": 0, "speaking": false, "levels": []}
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
