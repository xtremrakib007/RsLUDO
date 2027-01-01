class_name VoiceChat
extends Node
## Voice chat for an online match, live like a phone call. Microphone audio
## (VoiceMic) is turned into 16 kHz ADPCM (VoiceCodec) and sent to the game server
## in short pieces, only while the player is actually talking. Other players'
## voices play after each other without holes.
##
## Recording and playing are done by the phone or browser itself (VoiceDevice), which
## also takes out echo and noise. Without one (computers, apps built without the
## Android plugin) the engine's microphone and one AudioStreamGenerator per player are used.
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
## Pauses between words are turned down to this, so room noise is not heard in them.
const PAUSE_GAIN := 0.35
## Noise is never made louder than this.
const MAX_HEARD_NOISE := 0.015
## Silence put in front of each new burst of someone's voice, to absorb network jitter.
## It grows when their pieces come late, and shrinks again while all goes well.
const MIN_PAD_MS := 120.0
const MAX_PAD_MS := 320.0
## With less than this left to play and nothing new, the last sound is drawn out and
## faded, so a late piece is a soft dip instead of a hole in a word.
const RUNNING_DRY_MS := 45.0
const STRETCH_MS := 60
## Voice waiting beyond what the network needs is played a little faster, unnoticed.
const SPARE_MS := 70.0
const WATCH_PIECES := 25
## A voice further behind than this (after a network hiccup) leaves out its pauses,
## and further than MAX_BEHIND_MS anything.
const BEHIND_MS := 300
const MAX_BEHIND_MS := 550
## How much louder than the expected echo of the loudspeaker the player must be.
const VOICE_OVER_ECHO := 2.5
## Enough to go on, once the player is talking, so their words are not cut to bits.
const KEEP_OVER_ECHO := 1.3
## Pieces in a row that must sound like echo before a talking player is cut off.
const ECHO_PIECES := 4
## The echo of a voice can still be heard this long after it was played.
const ECHO_TAIL_MS := 400
const SPEAKER_BUS := "RsVoices"
const ANDROID_MIC := "android.permission.RECORD_AUDIO"

## Sends one request to the server (a Dictionary). Set by the owner.
var send_request: Callable
var listening := false
var mic := false
## player id -> true for players this player muted.
var muted: Dictionary = {}

## The phone's or browser's own voice sound; null where voice uses the engine's.
var device: VoiceDevice
var _device_mic := false
var _device_silent_ms := 0
var _device_heard := false
var _mic_input: VoiceMic
var _downsampler: VoiceCodec.Downsampler
var _piece_ms := OLD_SERVER_PIECE_MS
var _pending := PackedFloat32Array()
var _lead_in: Array[PackedFloat32Array] = []
var _hangover := 0
var _noise := MIN_VOICE / VOICE_OVER_NOISE
var _gain := 1.0
## The gain at the end of the last piece sent; the next one starts from it.
var _sent_gain := 0.0
var _encoder := VoiceCodec.Encoder.new()
var _echo_pieces := 0
## Loudness of the echo in the microphone compared with the voices played (learned).
var _echo_ratio := 1.0
var _seq := 0
var _local_speaking := false
var _waiting_permission := false
## player id -> { "player": AudioStreamPlayer, "playback": AudioStreamGeneratorPlayback, "until_ms": int,
## "levels": Array of [until ms, loudness] } and what _new_stream sets
var _speakers: Dictionary = {}
## Not every phone takes the loudspeaker's echo out of the microphone, so while
## someone else is heard the microphone is only sent when the player is clearly
## louder than that echo (see _most_echo). Everybody can talk at once and nobody hears themselves.
## Browsers cancel echo themselves.
var echo_guard := not OS.has_feature("web")


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	device = VoiceDevice.make()


## Voice streams of players that just stopped, kept for a moment (see _retire_player).
static var _retired_streams: Array[Dictionary] = []
const RETIRE_MS := 1000


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		# Sound from before the app went to the background is no longer live.
		_pending = PackedFloat32Array()
		if _device_mic:
			device.skip_recorded()
		if _mic_input != null:
			_mic_input.skip_recorded()


func _exit_tree() -> void:
	_stop_mic()
	for id in _speakers:
		_silence(id)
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
			if device != null:
				device.stop(player_id)
			else:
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
	_echo_pieces = 0
	if device != null:
		_device_mic = true
		_device_silent_ms = Time.get_ticks_msec()
		_device_heard = false
		device.start_mic()
		return
	if _mic_input == null:
		_mic_input = VoiceMic.shared(get_tree())
		_mic_input.failed.connect(_on_mic_failed)
	_mic_input.open()


func _on_mic_failed(reason: String) -> void:
	set_mic(false)
	mic_unavailable.emit(reason)


func _stop_mic() -> void:
	_waiting_permission = false
	if _device_mic:
		_device_mic = false
		device.stop_mic()
	if _mic_input != null:
		_mic_input.failed.disconnect(_on_mic_failed)
		_mic_input.close()
		_mic_input = null
	_set_local_speaking(false)


## The device's microphone: takes what it recorded, and tells the player when it does not work.
func _read_device() -> void:
	var recorded := device.read()
	if not recorded.is_empty():
		# A blocked microphone gives exact silence.
		_device_heard = _device_heard or VoiceCodec.rms(recorded) > 0.0
		if _device_heard:
			_device_silent_ms = Time.get_ticks_msec()
		feed_voice(recorded)
	var state := device.mic_state()
	var problem := VoiceMic.web_problem(state)
	if state != "on":
		_device_silent_ms = Time.get_ticks_msec() # Still waiting for the player's answer.
	elif Time.get_ticks_msec() - _device_silent_ms > VoiceMic.SILENT_MS:
		problem = "No sound from the microphone. Check that it is not blocked or in use by another app."
	if not problem.is_empty():
		_on_mic_failed(problem)


func _process(_delta: float) -> void:
	if _device_mic and mic:
		_read_device()
	if _mic_input != null and mic:
		var recorded := _mic_input.read()
		if not recorded.is_empty():
			feed_microphone(recorded)
	for id in _speakers:
		var entry: Dictionary = _speakers[id]
		_bridge_gap(entry)
		var speaking := Time.get_ticks_msec() < int(entry.until_ms)
		if bool(entry.get("speaking", false)) != speaking:
			entry["speaking"] = speaking
			speaking_changed.emit(id, speaking)


## Microphone audio (stereo frames at the mix rate). Public so tests can feed it.
func feed_microphone(frames: PackedVector2Array) -> void:
	if _downsampler == null:
		_downsampler = VoiceCodec.Downsampler.new(AudioServer.get_mix_rate(), VoiceCodec.RATE)
	feed_voice(_downsampler.push(frames))


## Microphone sound as it is sent: 16 kHz mono.
func feed_voice(samples: PackedFloat32Array) -> void:
	_pending.append_array(samples)
	var size := piece_samples()
	while _pending.size() >= size:
		var piece := _pending.slice(0, size)
		_pending = _pending.slice(size)
		_handle_piece(piece)


func _handle_piece(piece: PackedFloat32Array) -> void:
	var level := VoiceCodec.rms(piece)
	var talking := level >= maxf(MIN_VOICE, _noise * VOICE_OVER_NOISE)
	# The noise level follows quiet moments at once and loud ones very slowly.
	_noise = clampf(minf(level, _noise * 1.02), MIN_VOICE / VOICE_OVER_NOISE, MAX_NOISE)
	if echo_guard:
		var played := _played_level()
		if played > 0.0 and _is_echo(level, played):
			_echo_pieces += 1
			if _hangover == 0 or _echo_pieces >= ECHO_PIECES:
				if _hangover > 0:
					_send_piece(piece, 0.0) # Fade out; a sudden stop would click.
				_hangover = 0
				_lead_in.clear()
				_set_local_speaking(false)
				return
			talking = false
		else:
			_echo_pieces = 0
	if talking:
		_follow_voice(level)
		# Start of a burst: send the quiet moment before it too, so the first word is whole.
		if _hangover == 0:
			_begin_burst()
			for earlier in _lead_in:
				_send_piece(earlier, _gain)
			_lead_in.clear()
		_hangover = _hangover_pieces()
		_send_piece(piece, _gain)
	elif _hangover > 0:
		_hangover -= 1
		# The soft end of a word is kept, the pause after it is turned down, then faded out.
		# A device has taken the noise out already: soft sounds in a pause are speech.
		var ending := _hangover_pieces() - _hangover <= 2
		_send_piece(piece, 0.0 if _hangover == 0 else (_gain if ending or device != null else _gain * PAUSE_GAIN))
	else:
		_lead_in.append(piece)
		if _lead_in.size() > ceili(float(LEAD_IN_MS) / _piece_ms):
			_lead_in.pop_front()
	_set_local_speaking(_hangover > 0)


func _hangover_pieces() -> int:
	return ceili(float(HANGOVER_MS) / _piece_ms)


## True when the microphone most likely hears only the loudspeaker. Learns how loud
## the echo is: with headphones it soon expects none, and never blocks the player.
func _is_echo(level: float, played: float) -> bool:
	var ratio := level / played
	_echo_ratio = minf(_echo_ratio, _most_echo())
	var talking := _hangover > 0
	var echo := ratio < _echo_ratio * (KEEP_OVER_ECHO if talking else VOICE_OVER_ECHO)
	# What is heard while the player talks says little about the echo.
	if not talking:
		_echo_ratio = clampf(lerpf(_echo_ratio, ratio, 0.15 if echo else 0.01), 0.005, _most_echo())
	return echo


## Where the phone takes the echo out, only a soft rest of it can be left.
func _most_echo() -> float:
	return 0.2 if device != null and device.cancels_echo() else 4.0


## Brings every voice to about the same loudness, without lifting the noise with it.
func _follow_voice(level: float) -> void:
	var most := clampf(MAX_HEARD_NOISE / _noise, 1.0, MAX_GAIN)
	var wanted := clampf(TARGET_VOICE / level, 0.5, most)
	_gain = lerpf(_gain, wanted, 0.5 if wanted < _gain else 0.25)


## A skipped number tells listeners that this is a new burst, not a late piece.
func _begin_burst() -> void:
	_seq += 1
	_sent_gain = 0.0
	_encoder = VoiceCodec.Encoder.new()


## Sends a piece, its loudness gliding from where the last one ended to `gain`.
func _send_piece(piece: PackedFloat32Array, gain: float) -> void:
	var peak := 0.0
	for v in piece:
		peak = maxf(peak, absf(v))
	if peak * gain > 0.95:
		gain = 0.95 / peak
	var out := PackedFloat32Array()
	out.resize(piece.size())
	var step := (gain - _sent_gain) / piece.size()
	for i in piece.size():
		out[i] = clampf(piece[i] * (_sent_gain + step * i), -1.0, 1.0)
	_sent_gain = gain
	if not send_request.is_valid():
		return
	_seq += 1
	send_request.call({"type": "VOICE_DATA", "seq": _seq, "data": Marshalls.raw_to_base64(_encoder.encode(out))})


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
	var seq := int(message.get("seq", 0))
	var new_burst: bool = seq != int(entry.last_seq) + 1
	entry.last_seq = seq
	var level := VoiceCodec.rms(samples)
	var waiting := _waiting_ms(entry)
	if waiting > MAX_BEHIND_MS or (waiting > BEHIND_MS and level < MIN_VOICE):
		entry.joined = false
		return
	if waiting < 1.0:
		var pad := float(entry.pad_ms)
		if new_burst:
			entry.pad_ms = maxf(MIN_PAD_MS, pad - 10.0)
		else:
			# Late in the middle of a word. The hole has already moved everything after
			# it back, so go on almost at once, and leave more room next time.
			entry.pad_ms = minf(pad + 60.0, MAX_PAD_MS)
			pad = 20.0
		# A little silence first, so late pieces do not cause gaps.
		var silence := PackedFloat32Array()
		silence.resize(int(pad * VoiceCodec.RATE / 1000.0))
		_play(entry, silence)
		entry.last_value = 0.0
		entry.joined = false
		entry.lowest_ms = INF
		entry.watched = 0
	else:
		samples = _keep_up(entry, waiting, samples)
	if not entry.joined:
		_smooth_start(samples, float(entry.last_value))
	entry.joined = true
	entry.bridged = false
	entry.last_value = samples[samples.size() - 1]
	entry.tail = samples if level > MIN_VOICE else PackedFloat32Array()
	_play(entry, samples)
	entry.levels.append([int(entry.until_ms), level])


## Milliseconds of this voice still to be played.
func _waiting_ms(entry: Dictionary) -> float:
	if device != null:
		return device.waiting_ms(entry.id)
	var playback: AudioStreamGeneratorPlayback = entry.playback
	if playback == null:
		return 0.0
	return maxf(0.0, (int(entry.capacity) - playback.get_frames_available()) * 1000.0 / VoiceCodec.RATE)


func _play(entry: Dictionary, samples: PackedFloat32Array) -> void:
	if device != null:
		device.play(entry.id, samples)
	else:
		var playback: AudioStreamGeneratorPlayback = entry.playback
		if playback != null and playback.can_push_buffer(samples.size()):
			var frames := PackedVector2Array()
			frames.resize(samples.size())
			for i in samples.size():
				frames[i] = Vector2(samples[i], samples[i])
			playback.push_buffer(frames)
	entry.until_ms = Time.get_ticks_msec() + int(_waiting_ms(entry))


## When more is waiting than the network has needed for a while, plays the piece a
## few milliseconds shorter: a wave or two are left out where the sound repeats itself.
func _keep_up(entry: Dictionary, waiting: float, samples: PackedFloat32Array) -> PackedFloat32Array:
	entry.lowest_ms = minf(entry.lowest_ms, waiting)
	entry.watched += 1
	if entry.watched >= WATCH_PIECES:
		entry.spare_ms = float(entry.lowest_ms) - float(entry.pad_ms) * 0.5 - SPARE_MS
		entry.pad_ms = maxf(MIN_PAD_MS, float(entry.pad_ms) - 10.0)
		entry.lowest_ms = INF
		entry.watched = 0
	if float(entry.spare_ms) <= 0.0:
		return samples
	var shorter := shorten(samples)
	entry.spare_ms = float(entry.spare_ms) - (samples.size() - shorter.size()) * 1000.0 / VoiceCodec.RATE
	return shorter


## Leaves out one repeat of the sound (5 to 15 ms) and blends over the cut.
static func shorten(samples: PackedFloat32Array) -> PackedFloat32Array:
	const BLEND := 160
	if samples.size() < 600:
		return samples
	var cut := _repeat_length(samples, 0, BLEND)
	var out := samples.slice(cut)
	for i in BLEND:
		out[i] = lerpf(samples[i], out[i], float(i) / BLEND)
	return out


## The shift (80 to 240 samples) after which the sound at `from` best repeats itself.
static func _repeat_length(samples: PackedFloat32Array, from: int, length: int) -> int:
	var best := 80
	var best_score := -INF
	for shift in range(80, 241, 2):
		var same := 0.0
		var energy := 0.0001
		for i in range(from, from + length, 4):
			var other := samples[i + shift]
			same += samples[i] * other
			energy += other * other
		var score := same / sqrt(energy)
		if score > best_score:
			best_score = score
			best = shift
	return best


## About to run out in the middle of a word: repeats the last sound while fading it.
## (A device does this itself, in time also while the game is busy.)
func _bridge_gap(entry: Dictionary) -> void:
	if device != null or entry.bridged or not entry.joined or not entry.player.playing or _waiting_ms(entry) > RUNNING_DRY_MS:
		return
	entry.bridged = true
	var tail: PackedFloat32Array = entry.tail
	if tail.size() < 480:
		return
	var repeat := _repeat_length(tail, tail.size() - 400, 160)
	var drawn_out := PackedFloat32Array()
	drawn_out.resize(STRETCH_MS * VoiceCodec.RATE / 1000)
	for i in drawn_out.size():
		drawn_out[i] = tail[tail.size() - repeat + i % repeat] * (1.0 - float(i) / drawn_out.size())
	_play(entry, drawn_out)
	entry.last_value = 0.0
	entry.joined = false
	entry.pad_ms = minf(float(entry.pad_ms) + 40.0, MAX_PAD_MS)


## Takes away the jump between the last value played and a piece that does not follow it.
static func _smooth_start(samples: PackedFloat32Array, last_value: float) -> void:
	const LENGTH := 64
	var jump := last_value - samples[0]
	for i in mini(LENGTH, samples.size()):
		samples[i] += jump * (1.0 - float(i) / LENGTH)


## A stream that has just started playing.
func _new_stream(entry: Dictionary) -> void:
	if device == null:
		entry.playback = entry.player.get_stream_playback()
		entry.capacity = entry.playback.get_frames_available() if entry.playback != null else 0
	entry.merge({"last_seq": -1, "last_value": 0.0, "joined": false, "bridged": true, "tail": PackedFloat32Array(), "lowest_ms": INF, "watched": 0, "spare_ms": 0.0}, true)


func _speaker(id: String) -> Dictionary:
	if _speakers.has(id):
		var known: Dictionary = _speakers[id]
		if device == null and not known.player.playing:
			known.player.play()
			_new_stream(known)
		return known
	var entry := {"id": id, "player": null, "until_ms": 0, "speaking": false, "levels": [], "pad_ms": MIN_PAD_MS}
	if device == null:
		entry.player = _engine_player()
	_new_stream(entry)
	_speakers[id] = entry
	return entry


func _engine_player() -> AudioStreamPlayer:
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = VoiceCodec.RATE
	generator.buffer_length = 1.5
	var player := AudioStreamPlayer.new()
	player.stream = generator
	player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	player.bus = _speaker_bus()
	add_child(player)
	player.play()
	return player


func _silence(id: String) -> void:
	if device != null:
		device.stop(id)
	else:
		_retire_player(_speakers[id].player)


## Voices share a bus with a limiter, so several talking at once do not crackle. The bus
## comes from default_bus_layout.tres: adding buses while the game runs silences the
## game's own sounds in browsers.
static func _speaker_bus() -> StringName:
	var bus := AudioServer.get_bus_index(SPEAKER_BUS)
	if bus < 0:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, SPEAKER_BUS)
	if AudioServer.get_bus_effect_count(bus) == 0:
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -1.0
		AudioServer.add_bus_effect(bus, limiter)
	return SPEAKER_BUS


## Players whose voice is currently set up for playback.
func speaker_ids() -> Array:
	return _speakers.keys()


## A player left the match or turned voice off.
func forget_speaker(id: String) -> void:
	if not _speakers.has(id):
		return
	_silence(id)
	_speakers.erase(id)
	speaking_changed.emit(id, false)


func _clear_speakers() -> void:
	for id in _speakers.keys():
		forget_speaker(id)
