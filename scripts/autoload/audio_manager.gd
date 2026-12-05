extends Node
## Central SFX service. Sounds are synthesized at runtime so Android exports do
## not depend on missing/imported audio assets. Each effect is cached as WAV PCM.

const SAMPLE_RATE := 22050
const SETTINGS_PATH := "user://audio.cfg"

var sfx_enabled := true
var sfx_volume := 0.85
const MAX_AUDIO_VOICES := 8
var _cache: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_voice := 0
var _dice_roll_player: AudioStreamPlayer
var _dice_roll_fade: Tween
var _dice_roll_active := false


func _ready() -> void:
	_load_settings()
	_dice_roll_player = AudioStreamPlayer.new()
	_dice_roll_player.name = "DiceRollLoop"
	_dice_roll_player.stream = _build_dice_roll_loop()
	add_child(_dice_roll_player)


func set_sfx_enabled(enabled: bool) -> void:
	sfx_enabled = enabled
	if not enabled:
		stop_dice_roll()
	_save_settings()


func set_sfx_volume(volume: float) -> void:
	sfx_volume = clampf(volume, 0.0, 1.0)
	if _dice_roll_active and _dice_roll_player != null:
		_dice_roll_player.volume_db = linear_to_db(maxf(sfx_volume * 0.42, 0.0001))
		if sfx_volume <= 0.001:
			stop_dice_roll()
	_save_settings()


func play_ui() -> void:
	_play("ui")


## Starts a dedicated seamless loop for the full duration of the visual roll.
## A dedicated voice prevents other SFX from interrupting or overlapping it.
func start_dice_roll() -> void:
	if not sfx_enabled or sfx_volume <= 0.001 or _dice_roll_player == null:
		return
	if _dice_roll_fade != null and _dice_roll_fade.is_valid():
		_dice_roll_fade.kill()
	if not _dice_roll_player.playing:
		_dice_roll_player.stream = _build_dice_roll_loop()
		_dice_roll_player.volume_db = -48.0
		_dice_roll_player.play()
	_dice_roll_active = true
	_dice_roll_fade = create_tween()
	_dice_roll_fade.tween_property(_dice_roll_player, "volume_db", linear_to_db(maxf(sfx_volume * 0.42, 0.0001)), 0.10).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


## Fades the rolling sound out smoothly, then releases its dedicated voice.
func stop_dice_roll() -> void:
	if _dice_roll_player == null or not _dice_roll_player.playing:
		_dice_roll_active = false
		return
	if _dice_roll_fade != null and _dice_roll_fade.is_valid():
		_dice_roll_fade.kill()
	_dice_roll_active = false
	_dice_roll_fade = create_tween()
	_dice_roll_fade.tween_property(_dice_roll_player, "volume_db", -48.0, 0.12).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_dice_roll_fade.tween_callback(_dice_roll_player.stop)


## Backwards-compatible one-shot entry point for older callers.
func play_dice_roll() -> void:
	start_dice_roll()


func play_dice_land(value: int = 1) -> void:
	_play("dice_land", 0.92 + float(clampi(value, 1, 6)) * 0.025)


func play_pawn_step() -> void:
	# Small pitch changes keep repeated footsteps from sounding like a loop.
	_play("step", randf_range(0.86, 1.14))


func play_capture() -> void:
	_play("capture_start")


## Original comic, brass-and-drum filmi sting for a capture (no sampled movie audio).
func play_capture_filmi() -> void:
	_play("capture_filmi", randf_range(0.96, 1.04))


func play_capture_impact(style_name: String) -> void:
	# The weapon name selects its own impact sound; it is never rendered as popup text.
	match style_name:
		"Blaster", "ZAP!":
			_play("capture_zap", randf_range(0.96, 1.04))
		"Sword", "SWISH!":
			_play("capture_slash", randf_range(0.94, 1.06))
		"Hammer", "BONK!":
			_play("capture_bonk", randf_range(0.94, 1.06))
		_:
			_play("capture_poof", randf_range(0.96, 1.04))


func play_capture_launch() -> void:
	_play("capture_launch")


func play_pawn_land() -> void:
	_play("step_land", randf_range(0.94, 1.06))


func play_pawn_home() -> void:
	_play("home")


func play_ladder() -> void:
	_play("ladder")


func play_snake() -> void:
	_play("snake")


func play_win() -> void:
	_play("win")


func _play(effect: String, pitch: float = 1.0) -> void:
	if not sfx_enabled or sfx_volume <= 0.001:
		return
	if not _cache.has(effect):
		_cache[effect] = _build_stream(effect)
	var player: AudioStreamPlayer
	# Reuse a small voice pool instead of creating/freeing a node for every footstep.
	for candidate in _players:
		if not candidate.playing:
			player = candidate
			break
	if player == null:
		if _players.size() < MAX_AUDIO_VOICES:
			player = AudioStreamPlayer.new()
			add_child(player)
			_players.append(player)
		else:
			player = _players[_next_voice % _players.size()]
			_next_voice += 1
			player.stop()
	player.stream = _cache[effect]
	player.volume_db = linear_to_db(sfx_volume) - 4.0
	player.pitch_scale = pitch
	player.play()


## A periodic, band-limited rattle bed. Every component completes an integer
## number of cycles per loop, so the loop boundary has no discontinuous click.
func _build_dice_roll_loop() -> AudioStreamWAV:
	const LOOP_SECONDS := 0.4
	var frames := int(SAMPLE_RATE * LOOP_SECONDS)
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	for i in frames:
		var t := float(i) / float(frames)
		var rumble := sin(TAU * 75.0 * t) * 0.42 + sin(TAU * 110.0 * t) * 0.25
		var rattle := sin(TAU * 175.0 * t) * 0.18 + sin(TAU * 225.0 * t) * 0.10
		var pulse := 0.72 + 0.20 * sin(TAU * 7.5 * t)
		var sample := clampf((rumble + rattle) * pulse * 0.58, -1.0, 1.0)
		pcm.encode_s16(i * 2, int(sample * 32767.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## A short original comic-cinema sting: rising brass-like harmonics with two
## soft tabla-style low hits. Synthesized locally so Android needs no audio asset.
func _build_filmi_capture_stream() -> AudioStreamWAV:
	const DURATION := 0.92
	var frames := int(SAMPLE_RATE * DURATION)
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 72194
	for i in frames:
		var t := float(i) / float(frames)
		var f := 210.0 + 250.0 * sin(minf(t * 1.35, 1.0) * PI * 0.5) + 55.0 * sin(t * TAU * 2.0)
		phase += TAU * f / float(SAMPLE_RATE)
		var brass := sin(phase) * 0.58 + sin(phase * 2.0) * 0.24 + sin(phase * 3.01) * 0.10
		var drum_env := exp(-t * 18.0) * (1.0 if t < 0.18 else 0.0) + exp(-maxf(0.0, t - 0.48) * 22.0) * (1.0 if t >= 0.48 else 0.0)
		var drum := sin(TAU * (82.0 - 22.0 * t) * t) * drum_env * 0.62
		var rattle := rng.randf_range(-1.0, 1.0) * drum_env * 0.12
		var envelope := minf(t * 18.0, 1.0) * pow(maxf(0.0, 1.0 - t), 0.48)
		var sample := clampf((brass * 0.52 + drum + rattle) * envelope * 0.82, -1.0, 1.0)
		pcm.encode_s16(i * 2, int(sample * 32767.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm
	return stream


func _build_stream(effect: String) -> AudioStreamWAV:
	if effect == "capture_filmi":
		return _build_filmi_capture_stream()
	var duration := 0.12
	var f0 := 440.0
	var f1 := 220.0
	var noise := 0.0
	var harmonics := 0.0
	match effect:
		"ui":
			duration = 0.075
			f0 = 880.0
			f1 = 620.0
		"dice_roll":
			duration = 0.48
			f0 = 180.0
			f1 = 90.0
			noise = 0.82
		"dice_land":
			duration = 0.18
			f0 = 520.0
			f1 = 250.0
			harmonics = 0.45
		"step":
			duration = 0.09
			f0 = 260.0
			f1 = 150.0
			noise = 0.22
		"capture_start":
			duration = 0.28
			f0 = 260.0
			f1 = 520.0
			noise = 0.32
			harmonics = 0.65
		"capture_zap":
			duration = 0.34
			f0 = 980.0
			f1 = 180.0
			noise = 0.72
			harmonics = 0.9
		"capture_slash":
			duration = 0.25
			f0 = 760.0
			f1 = 120.0
			noise = 0.88
			harmonics = 0.45
		"capture_bonk":
			duration = 0.38
			f0 = 145.0
			f1 = 55.0
			noise = 0.4
			harmonics = 1.0
		"capture_poof":
			duration = 0.46
			f0 = 420.0
			f1 = 170.0
			noise = 0.7
			harmonics = 0.75
		"capture_launch":
			duration = 0.3
			f0 = 220.0
			f1 = 880.0
			noise = 0.58
			harmonics = 0.8
		"step_land":
			duration = 0.11
			f0 = 180.0
			f1 = 95.0
			noise = 0.42
			harmonics = 0.25
		"home":
			duration = 0.32
			f0 = 660.0
			f1 = 990.0
			harmonics = 0.6
		"ladder":
			duration = 0.42
			f0 = 360.0
			f1 = 920.0
			harmonics = 0.35
		"snake":
			duration = 0.52
			f0 = 240.0
			f1 = 95.0
			noise = 0.65
		"win":
			duration = 0.9
			f0 = 523.25
			f1 = 1046.5
			harmonics = 0.8

	var frames := int(SAMPLE_RATE * duration)
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(hash(effect))
	for i in frames:
		var t := float(i) / float(maxi(frames - 1, 1))
		var envelope := pow(maxf(0.0, 1.0 - t), 1.35)
		if t < 0.06:
			envelope *= t / 0.06
		var frequency := lerpf(f0, f1, t)
		phase += TAU * frequency / float(SAMPLE_RATE)
		var fundamental := sin(phase)
		var harmonic := sin(phase * 2.01) * harmonics
		var hiss := rng.randf_range(-1.0, 1.0) * noise
		var sample := clampf((fundamental * 0.72 + harmonic * 0.22 + hiss * 0.28) * envelope * 0.72, -1.0, 1.0)
		pcm.encode_s16(i * 2, int(sample * 32767.0))

	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm
	return stream


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		sfx_enabled = bool(cfg.get_value("audio", "sfx_enabled", true))
		sfx_volume = clampf(float(cfg.get_value("audio", "sfx_volume", 0.85)), 0.0, 1.0)


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "sfx_enabled", sfx_enabled)
	cfg.set_value("audio", "sfx_volume", sfx_volume)
	var error := cfg.save(SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save audio settings (error %d)." % error)
