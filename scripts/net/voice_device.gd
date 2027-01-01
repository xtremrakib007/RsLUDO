class_name VoiceDevice
extends RefCounted
## The sound hardware for voice chat, outside the game engine's own sound: recording and
## playing go on by themselves while the game is busy drawing, and the phone or browser
## takes echo and noise out of the voice, as in a call.
##
## Sound is 16 kHz mono, -1..1. Where there is no such device (`make` gives null),
## VoiceChat uses the engine's microphone and players as before.

## The app's Java plugin (addons/rsludo_ads/android, RsLudoVoice.java).
const ANDROID_PLUGIN := "RsLudoVoice"


static func make() -> VoiceDevice:
	if OS.has_feature("web"):
		return WebVoiceDevice.connect_page()
	if Engine.has_singleton(ANDROID_PLUGIN):
		return AndroidDevice.new(Engine.get_singleton(ANDROID_PLUGIN))
	return null


## Starts recording. Android: only with the microphone permission.
func start_mic() -> void: pass
func stop_mic() -> void: pass
## "asking", "on", "idle", or what went wrong (see VoiceMic.web_problem).
func mic_state() -> String: return "idle"
## What was recorded since the last call.
func read() -> PackedFloat32Array: return PackedFloat32Array()
## Throws away what was recorded and not read yet.
func skip_recorded() -> void: pass
## True when echo is taken out of the recording.
func cancels_echo() -> bool: return true

## Plays right after what this player's voice still has to play.
func play(_id: String, _samples: PackedFloat32Array) -> void: pass
## Milliseconds of this voice still to be played.
func waiting_ms(_id: String) -> float: return 0.0
## Silences this voice and forgets what it still had to play.
func stop(_id: String) -> void: pass


class AndroidDevice:
	extends VoiceDevice
	var _plugin: Object

	func _init(plugin: Object) -> void:
		_plugin = plugin

	func start_mic() -> void: _plugin.startMic()
	func stop_mic() -> void: _plugin.stopMic()
	func mic_state() -> String: return str(_plugin.micState())
	func read() -> PackedFloat32Array: return _plugin.read()
	func skip_recorded() -> void: _plugin.read()
	func cancels_echo() -> bool: return bool(_plugin.cancelsEcho())
	func play(id: String, samples: PackedFloat32Array) -> void: _plugin.play(id, samples)
	func waiting_ms(id: String) -> float: return float(_plugin.waitingMs(id))
	func stop(id: String) -> void: _plugin.stop(id)
