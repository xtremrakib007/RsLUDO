class_name VoiceMic
extends Node
## The device's microphone for voice chat. It records on a muted bus (never played
## back) and works around how Godot 4.4 opens and closes the microphone:
##
## - Android: up to Godot 4.5 a microphone that was stopped can never be started
##   again until the app restarts (the engine does not release its recorder; fixed
##   in 4.6). So once opened it stays open and close() only throws the sound away.
##   Nothing is sent while the player's mic is off.
## - Everywhere: the engine drops the microphone stream for good when the sound
##   thread runs ahead of the recording, which is common just after opening. The
##   stream is started again whenever that happens.
## - Browsers: the engine hides a refused permission. The request is watched so the
##   player can be told, and echo cancelling and noise reduction are asked for.
##
## It lives next to the screens, not in them, so it survives from match to match.

## The microphone cannot be used; `reason` is for the player.
signal failed(reason: String)

const BUS := "RsVoiceMic"
const NODE_NAME := "RsVoiceMicInput"
const CHECK_MS := 150
## The stream may stop this often without any sound in between before the microphone
## counts as broken. Once sound arrives the count starts again: short stops are normal.
const MAX_RESTARTS := 20
## Speech lies between these (Hz). Rumble and handling noise below and hiss above are
## taken out by the engine before the sound is made smaller.
const LOW_CUT_HZ := 100.0
const HIGH_CUT_HZ := 6800.0
## Only exact silence for this long means the microphone is blocked or switched off.
const SILENT_MS := 4000

const _WEB_HOOK := """(function () {
	var md = navigator.mediaDevices;
	var s = window.rsVoiceMic || (window.rsVoiceMic = { state: 'idle', turn: 0, hooked: false });
	if (!md || !md.getUserMedia) { s.state = 'unsupported'; return; }
	s.state = 'asking';
	if (s.hooked) { return; }
	s.hooked = true;
	var ask = md.getUserMedia.bind(md);
	md.getUserMedia = function () {
		var turn = ++s.turn;
		s.state = 'asking';
		return ask({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true } }).then(function (stream) {
			if (turn !== s.turn) {
				stream.getTracks().forEach(function (t) { t.stop(); });
				throw new DOMException('Turned off while asking', 'AbortError');
			}
			s.state = 'on';
			return stream;
		}, function (e) {
			if (turn === s.turn) { s.state = e.name || 'Error'; }
			throw e;
		});
	};
})();"""

var is_open := false

var _player: AudioStreamPlayer
var _capture: AudioEffectCapture
## Streams used since the microphone was opened. The engine closes the microphone
## when one of them is freed, so they are kept until it should really close.
var _held: Array[AudioStreamPlayback] = []
var _restarts := 0
var _next_check_ms := 0
var _silent_since_ms := 0
var _heard := false


## The one microphone of the app, made on first use.
static func shared(tree: SceneTree) -> VoiceMic:
	var known := tree.root.get_node_or_null(NODE_NAME) as VoiceMic
	if known != null:
		return known
	var made := VoiceMic.new()
	made.name = NODE_NAME
	made.process_mode = Node.PROCESS_MODE_ALWAYS
	tree.root.add_child(made)
	return made


## True where the engine cannot open the microphone a second time.
static func must_stay_open(os_name: String, engine: Dictionary) -> bool:
	return os_name == "Android" and int(engine.major) == 4 and int(engine.minor) < 6


func open() -> void:
	if is_open:
		return
	if not ProjectSettings.get_setting("audio/driver/enable_input", false):
		failed.emit("Voice input is not available in this build.")
		return
	is_open = true
	_heard = false
	_restarts = 0
	_silent_since_ms = Time.get_ticks_msec()
	_next_check_ms = Time.get_ticks_msec() + CHECK_MS
	var bus := ensure_bus()
	_capture = AudioServer.get_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1) as AudioEffectCapture
	_capture.clear_buffer()
	if OS.has_feature("web"):
		JavaScriptBridge.eval(_WEB_HOOK, true)
	if _player == null:
		_player = AudioStreamPlayer.new()
		_player.stream = AudioStreamMicrophone.new()
		_player.bus = BUS
		_player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
		add_child(_player)
	if not _player.playing:
		_start_stream()


func close() -> void:
	if not is_open:
		return
	is_open = false
	_capture = null
	if must_stay_open(OS.get_name(), Engine.get_version_info()):
		return
	if OS.has_feature("web"):
		# A permission question still open must not switch the microphone on later.
		JavaScriptBridge.eval("if (window.rsVoiceMic) { window.rsVoiceMic.turn++; window.rsVoiceMic.state = 'idle'; }", true)
	if _player != null:
		_player.stop()
		_player.queue_free()
		_player = null
	_held.clear()


## Sound recorded since the last call (stereo frames at the mix rate).
func read() -> PackedVector2Array:
	if _capture == null:
		return PackedVector2Array()
	var frames := _capture.get_buffer(_capture.get_frames_available())
	if not _heard or _restarts > 0:
		for f in frames:
			if f != Vector2.ZERO:
				_heard = true
				_restarts = 0
				break
	return frames


## Throws away sound recorded so far, e.g. from before the app was in the background.
func skip_recorded() -> void:
	if _capture != null:
		_capture.clear_buffer()


## A muted bus with a capture effect: the microphone is recorded, never played back.
## Like the voices' bus it is already in default_bus_layout.tres.
static func ensure_bus() -> int:
	var bus := AudioServer.get_bus_index(BUS)
	if bus < 0:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, BUS)
	if AudioServer.get_bus_effect_count(bus) == 0:
		var low_cut := AudioEffectHighPassFilter.new()
		low_cut.cutoff_hz = LOW_CUT_HZ
		low_cut.db = AudioEffectFilter.FILTER_12DB
		AudioServer.add_bus_effect(bus, low_cut)
		var high_cut := AudioEffectLowPassFilter.new()
		high_cut.cutoff_hz = HIGH_CUT_HZ
		high_cut.db = AudioEffectFilter.FILTER_24DB
		AudioServer.add_bus_effect(bus, high_cut)
		var capture := AudioEffectCapture.new()
		capture.buffer_length = 0.5
		AudioServer.add_bus_effect(bus, capture)
	AudioServer.set_bus_mute(bus, true)
	return bus


## What to tell the player when a browser refuses the microphone ("" = no problem).
static func web_problem(state: String) -> String:
	match state:
		"", "idle", "asking", "on", "AbortError":
			return ""
		"NotAllowedError", "SecurityError":
			return "Allow the microphone for this page in your browser's settings to talk."
		"NotFoundError", "OverconstrainedError":
			return "No microphone was found on this device."
		"NotReadableError":
			return "Another app is using the microphone. Close it and try again."
		"unsupported":
			return "This browser can't use the microphone here."
	return "The microphone could not be started."


func _start_stream() -> void:
	_player.play()
	var playback := _player.get_stream_playback() if _player.playing else null
	if playback != null:
		_held.append(playback)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if not is_open:
		return
	# Start a stopped stream at once: every moment without it is missing from the voice.
	if _heard and not _player.playing and _restarts < MAX_RESTARTS:
		_restarts += 1
		_start_stream()
	if now < _next_check_ms:
		return
	_next_check_ms = now + CHECK_MS
	var problem := ""
	if OS.has_feature("web"):
		var state := str(JavaScriptBridge.eval("window.rsVoiceMic ? window.rsVoiceMic.state : ''", true))
		problem = web_problem(state)
		if state != "on":
			_silent_since_ms = now # Still waiting for the player's answer.
	if problem.is_empty() and not _player.playing:
		if _restarts >= MAX_RESTARTS:
			problem = "The microphone could not be started."
		else:
			_restarts += 1
			_start_stream()
	if problem.is_empty() and not _heard and now - _silent_since_ms > SILENT_MS:
		problem = "No sound from the microphone. Check that it is not blocked or in use by another app."
	if not problem.is_empty():
		close()
		failed.emit(problem)
