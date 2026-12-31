extends Node
## Central SFX service. Sounds are synthesized at runtime so Android exports do
## not depend on missing/imported audio assets. Each effect is cached as WAV PCM.

const SAMPLE_RATE := 22050
const SETTINGS_PATH := "user://audio.cfg"

const DEFAULT_SFX_VOLUME := 1.0
## Peak level every synthesized sound is normalized to (just under full scale).
const PEAK_LEVEL := 0.97
## Soft saturation drive: lifts the quieter body of each sound so it is heard
## better on phone speakers, without raising the peak or hard clipping.
const LOUDNESS_DRIVE := 1.2
## Share of the master level used by the dice rolling loop (it plays under other sounds).
const DICE_ROLL_LEVEL := 0.75
## Ceiling of the master limiter that stops overlapping sounds from clipping.
const LIMITER_CEILING_DB := -0.5

var sfx_enabled := true
var sfx_volume := DEFAULT_SFX_VOLUME
const MAX_AUDIO_VOICES := 8
## Capture sounds made with layered noise, filters and decaying tones (see _build_realistic_stream).
const REALISTIC_EFFECTS := ["capture_start", "capture_sniper", "capture_bolt", "capture_hit", "capture_kick", "capture_whoosh", "capture_slash", "capture_bonk", "capture_fall", "capture_thunder", "capture_energy", "capture_boom"]
## Longer capture sounds, made ahead with the winning ones so an attack never waits.
const LONG_CAPTURE_EFFECTS := ["capture_thunder", "capture_energy", "capture_boom"]
## Cartoon capture sounds for the funny attacks (see _build_funny_stream): voices,
## whistles, clangs and boings, all synthesized here and made as loud as the rest.
const FUNNY_EFFECTS := ["capture_sneeze", "capture_cannon", "capture_giggle", "capture_clang", "capture_whistle", "capture_fall_whistle", "capture_boing", "capture_squeak", "capture_pop"]
## The sounds of winning a match (see _build_party_stream): the loudest in the game.
const PARTY_EFFECTS := ["win", "victory", "firework_launch", "firework_boom"]
const PARTY_DRIVE := 5.0
## The rocket's whistle stays under the fanfare: a full-level whistle hurts the ears.
const LAUNCH_LEVEL := 0.3
var _cache: Dictionary = {}
## Sounds being made in the background (see prepare_victory).
var _preparing: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_voice := 0
var _dice_roll_player: AudioStreamPlayer
var _dice_roll_fade: Tween
var _dice_roll_active := false


func _ready() -> void:
	_load_settings()
	_ensure_master_limiter()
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
		_dice_roll_player.volume_db = _dice_roll_db()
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
	_dice_roll_fade.tween_property(_dice_roll_player, "volume_db", _dice_roll_db(), 0.10).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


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


func _dice_roll_db() -> float:
	return linear_to_db(maxf(sfx_volume * DICE_ROLL_LEVEL, 0.0001))


## Sounds now play near full scale, so several at once (a capture over a
## footstep and the dice) could add up past 0 dBFS. A hard limiter on the
## master bus catches those peaks instead of letting them clip.
func _ensure_master_limiter() -> void:
	var bus := AudioServer.get_bus_index("Master")
	if bus < 0:
		return
	for i in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus, i) is AudioEffectHardLimiter:
			return
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = LIMITER_CEILING_DB
	AudioServer.add_bus_effect(bus, limiter)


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


## The attack's main sound: the rifle shot, the sword's cut, the hammer blow or the kick.
func play_capture_impact(style_name: String) -> void:
	match style_name:
		"Sniper":
			_play("capture_sniper", randf_range(0.97, 1.03))
		"Sword":
			_play("capture_slash", randf_range(0.95, 1.05))
		"Hammer":
			_play("capture_bonk", randf_range(0.95, 1.05))
		"Kick":
			_play("capture_kick", randf_range(0.95, 1.05))
		"Sneeze":
			_play("capture_sneeze", randf_range(0.97, 1.03))
		"Cannon":
			_play("capture_cannon", randf_range(0.97, 1.03))
		"Tickle":
			_play("capture_giggle", randf_range(0.97, 1.06))
		"Anvil":
			_play("capture_clang", randf_range(0.96, 1.04))
		"Armor":
			_play("capture_energy", randf_range(0.98, 1.02))
		"Sky Hero":
			_play("capture_boom", randf_range(0.96, 1.04))
		_:
			_play("capture_hit", randf_range(0.96, 1.04))


## Lightning striking close by.
func play_capture_thunder() -> void:
	_play("capture_thunder", randf_range(0.95, 1.05))


## Working a rifle bolt: lift, pull back, push forward, lock.
func play_capture_bolt() -> void:
	_play("capture_bolt", randf_range(0.97, 1.03))


## A bullet striking its target.
func play_capture_hit() -> void:
	_play("capture_hit", randf_range(0.95, 1.05))


## Air moving past: a swing, a lunge, a body thrown. Higher pitch is a faster, lighter swish.
func play_capture_whoosh(pitch: float = 1.0) -> void:
	_play("capture_whoosh", pitch * randf_range(0.95, 1.05))


## A body landing on the board.
func play_capture_fall() -> void:
	_play("capture_fall", randf_range(0.94, 1.06))


## A slide whistle going up and back down, for a pawn sailing through the air.
func play_capture_whistle(pitch: float = 1.0) -> void:
	_play("capture_whistle", pitch * randf_range(0.97, 1.03))


## The falling whistle of something dropping from the sky (the anvil).
func play_capture_fall_whistle() -> void:
	_play("capture_fall_whistle")


## A springy cartoon boing.
func play_capture_boing(pitch: float = 1.0) -> void:
	_play("capture_boing", pitch * randf_range(0.96, 1.04))


## A rubber squeak (a pawn squeezed into the cannon).
func play_capture_squeak() -> void:
	_play("capture_squeak", randf_range(0.95, 1.08))


## A cork pop (a cartoon prop appearing).
func play_capture_pop() -> void:
	_play("capture_pop", randf_range(0.95, 1.05))


## Giggling on its own, for a pawn still laughing as it rolls away.
func play_capture_giggle(pitch: float = 1.0) -> void:
	_play("capture_giggle", pitch * randf_range(0.97, 1.03))


func play_pawn_land() -> void:
	_play("step_land", randf_range(0.94, 1.06))


func play_pawn_home() -> void:
	_play("home")


func play_ladder() -> void:
	_play("ladder")


func play_snake() -> void:
	_play("snake")


## A short bright jingle: a player is home, or coins came in.
func play_win() -> void:
	_play("win")


## The fanfare for winning the match.
func play_victory() -> void:
	_play("victory")


## A rocket whistling up, and then bursting. Pitches differ so that no two sound the same.
func play_firework_launch() -> void:
	_play("firework_launch", randf_range(0.85, 1.2), LAUNCH_LEVEL)


func play_firework_boom() -> void:
	_play("firework_boom", randf_range(0.8, 1.15))


## Makes the long winning sounds in the background while a match is on, so the
## result screen opens without a pause.
func prepare_victory() -> void:
	for effect in PARTY_EFFECTS + LONG_CAPTURE_EFFECTS:
		if _cache.has(effect) or _preparing.has(effect):
			continue
		_preparing[effect] = WorkerThreadPool.add_task(func() -> void:
			var stream := _build_stream(effect)
			_keep_prepared.call_deferred(effect, stream))


func _keep_prepared(effect: String, stream: AudioStreamWAV) -> void:
	WorkerThreadPool.wait_for_task_completion(_preparing[effect])
	_preparing.erase(effect)
	if not _cache.has(effect):
		_cache[effect] = stream


func _exit_tree() -> void:
	for effect in _preparing:
		WorkerThreadPool.wait_for_task_completion(_preparing[effect])
	_preparing.clear()


func _play(effect: String, pitch: float = 1.0, level: float = 1.0) -> void:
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
	player.volume_db = linear_to_db(sfx_volume * level)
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
		var sample := clampf((rumble + rattle) * pulse * 0.9, -1.0, 1.0)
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


func _build_stream(effect: String) -> AudioStreamWAV:
	if REALISTIC_EFFECTS.has(effect):
		return _build_realistic_stream(effect)
	if FUNNY_EFFECTS.has(effect):
		return _to_stream(_build_funny_stream(effect))
	if PARTY_EFFECTS.has(effect):
		return _to_stream(_build_party_stream(effect), PARTY_DRIVE)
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

	var frames := int(SAMPLE_RATE * duration)
	var out := PackedFloat32Array()
	out.resize(frames)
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
		out[i] = (fundamental * 0.72 + harmonic * 0.22 + hiss * 0.28) * envelope
	return _to_stream(out)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		sfx_enabled = bool(cfg.get_value("audio", "sfx_enabled", true))
		sfx_volume = clampf(float(cfg.get_value("audio", "sfx_volume", DEFAULT_SFX_VOLUME)), 0.0, 1.0)


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "sfx_enabled", sfx_enabled)
	cfg.set_value("audio", "sfx_volume", sfx_volume)
	var error := cfg.save(SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save audio settings (error %d)." % error)


## Capture sounds built from layers: filtered noise for air, cracks and impacts,
## pitch-dropping sines for body and weight, inharmonic partials for metal, and
## delayed, darker copies for the echo of a gunshot outdoors. All original, made here.
func _build_realistic_stream(effect: String) -> AudioStreamWAV:
	var duration := 0.4
	match effect:
		"capture_start":
			duration = 0.6
		"capture_sniper":
			duration = 1.5
		"capture_bolt":
			duration = 0.62
		"capture_hit":
			duration = 0.3
		"capture_kick":
			duration = 0.4
		"capture_whoosh":
			duration = 0.34
		"capture_slash":
			duration = 0.7
		"capture_bonk":
			duration = 0.7
		"capture_fall":
			duration = 0.45
		"capture_thunder":
			duration = 1.8
		"capture_energy":
			duration = 1.0
		"capture_boom":
			duration = 1.0
	var frames := int(SAMPLE_RATE * duration)
	var out := PackedFloat32Array()
	out.resize(frames)
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(hash(effect))
	var dt := 1.0 / float(SAMPLE_RATE)
	# Filter states: low-pass (lp), slower low-pass for a band (lp2), high-pass memory (hp_prev).
	var lp := 0.0
	var lp2 := 0.0
	var hp_prev := 0.0
	var phase := 0.0
	for i in frames:
		var t := i * dt
		var n := rng.randf_range(-1.0, 1.0)
		var hp := n - hp_prev
		hp_prev = n
		var v := 0.0
		match effect:
			"capture_start":
				# A low, tense drum hit with a soft rumble.
				phase += TAU * (70.0 - 25.0 * minf(t / 0.4, 1.0)) * dt
				lp += 0.04 * (n - lp)
				v = sin(phase) * exp(-t * 6.0) * 0.8 + lp * exp(-t * 9.0) * 1.2 + hp * exp(-t * 120.0) * 0.2
			"capture_sniper":
				v = _gunshot(t, n, hp)
				lp += 0.06 * (n - lp)
				v += lp * exp(-t * 7.0) * 1.1
			"capture_bolt":
				# Four metallic clicks with a short slide between the 2nd and 3rd.
				for click in [0.0, 0.11, 0.34, 0.45]:
					var c: float = t - click
					if c >= 0.0 and c < 0.06:
						v += hp * exp(-c * 260.0) * 0.8
						v += sin(TAU * 3150.0 * c) * exp(-c * 90.0) * 0.35 + sin(TAU * 4870.0 * c) * exp(-c * 120.0) * 0.2
				if t > 0.13 and t < 0.32:
					lp += 0.25 * (hp - lp)
					v += lp * 0.25 * sin((t - 0.13) / 0.19 * PI)
			"capture_hit":
				# The thud of a bullet strike: a short punch and a dull slap.
				phase += TAU * (160.0 - 90.0 * minf(t / 0.12, 1.0)) * dt
				lp += 0.18 * (n - lp)
				v = sin(phase) * exp(-t * 28.0) * 0.9 + lp * exp(-t * 40.0) * 1.4 + hp * exp(-t * 300.0) * 0.4
			"capture_kick":
				# Shoe on body: a sharp slap on top of a deep thump.
				phase += TAU * (115.0 - 60.0 * minf(t / 0.2, 1.0)) * dt
				lp += 0.22 * (n - lp)
				v = sin(phase) * exp(-t * 16.0) * 1.0 + lp * exp(-t * 55.0) * 1.3 + hp * exp(-t * 400.0) * 0.5
			"capture_whoosh":
				# Air rushing past: noise through a band that sweeps up and back down.
				var e := sin(clampf(t / duration, 0.0, 1.0) * PI)
				var sweep := 0.05 + 0.25 * e
				lp += sweep * (n - lp)
				lp2 += 0.02 * (lp - lp2)
				v = (lp - lp2) * e * e * 2.6
			"capture_slash":
				# A fast swish, then the bright ring of a blade cutting through.
				var e := sin(clampf(t / 0.2, 0.0, 1.0) * PI)
				lp += (0.1 + 0.3 * e) * (n - lp)
				lp2 += 0.03 * (lp - lp2)
				v = (lp - lp2) * e * 2.2
				var ring := t - 0.12
				if ring > 0.0:
					v += (sin(TAU * 2350.0 * ring) * 0.35 + sin(TAU * 3720.0 * ring) * 0.22 + sin(TAU * 5890.0 * ring) * 0.12) * exp(-ring * 9.0)
					v += hp * exp(-ring * 200.0) * 0.4
			"capture_bonk":
				# A heavy hammer blow: deep thud, wooden knock and a little rattle.
				phase += TAU * (90.0 - 50.0 * minf(t / 0.3, 1.0)) * dt
				lp += 0.1 * (n - lp)
				v = sin(phase) * exp(-t * 8.0) * 1.0 + lp * exp(-t * 25.0) * 1.3
				v += sin(TAU * 410.0 * t) * exp(-t * 35.0) * 0.35 + hp * exp(-t * 180.0) * 0.35
			"capture_fall":
				# A body landing: a soft heavy thump and a scuff.
				phase += TAU * (80.0 - 35.0 * minf(t / 0.25, 1.0)) * dt
				lp += 0.08 * (n - lp)
				v = sin(phase) * exp(-t * 12.0) * 0.9 + lp * exp(-t * 14.0) * 1.0
			"capture_thunder":
				# A tearing crack, then a rumble that rolls away.
				var crackle := 1.0 if rng.randf() < 0.05 else 0.25
				lp += 0.035 * (n - lp)
				lp2 += 0.3 * (n - lp2)
				v = hp * crackle * exp(-t * 14.0) * 1.3 + lp2 * exp(-t * 18.0) * 1.2
				v += lp * (1.0 - exp(-t * 30.0)) * exp(-t * 2.2) * 3.2 * (0.7 + 0.3 * sin(t * 23.0) * sin(t * 9.0))
			"capture_energy":
				# Charging for 0.35 s with a rising hum, then a bright steady beam.
				if t < 0.35:
					phase += TAU * lerpf(180.0, 900.0, pow(t / 0.35, 2.0)) * dt
					v = (sin(phase) + 0.3 * sin(phase * 2.0)) * (t / 0.35) * 0.45
				else:
					var c := t - 0.35
					phase += TAU * (420.0 + 500.0 * exp(-c * 9.0)) * dt
					lp += 0.3 * (n - lp)
					v = (sin(phase) + 0.45 * sin(phase * 1.51) + 0.25 * sin(phase * 3.02)) * exp(-c * 4.5) * 0.7 + lp * exp(-c * 6.0) * 0.9
			"capture_boom":
				# A sonic boom: a punch, a deep drop and air rushing after it.
				phase += TAU * (42.0 + 95.0 * exp(-t * 14.0)) * dt
				lp += 0.07 * (n - lp)
				v = sin(phase) * exp(-t * 5.0) * 1.1 + n * exp(-t * 45.0) * 0.8 + lp * exp(-t * 4.0) * 1.3
		out[i] = v
	if effect == "capture_sniper":
		out = _add_echo(out, [0.13, 0.29, 0.52], [0.38, 0.22, 0.12])
	return _to_stream(out)


## Cartoon sounds: a voice made from harmonics shaped by vowel formants, slide
## whistles, a ringing anvil and a springy boing. All original, made here.
func _build_funny_stream(effect: String) -> PackedFloat32Array:
	var duration := 0.5
	match effect:
		"capture_sneeze":
			duration = 1.15
		"capture_cannon":
			duration = 1.4
		"capture_giggle":
			duration = 1.3
		"capture_clang":
			duration = 1.1
		"capture_whistle":
			duration = 1.0
		"capture_fall_whistle":
			duration = 0.56
		"capture_boing":
			duration = 0.7
		"capture_squeak":
			duration = 0.26
		"capture_pop":
			duration = 0.2
	var frames := int(SAMPLE_RATE * duration)
	var out := PackedFloat32Array()
	out.resize(frames)
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(hash(effect))
	var dt := 1.0 / float(SAMPLE_RATE)
	var lp := 0.0
	var hp_prev := 0.0
	var phase := 0.0
	for i in frames:
		var t := i * dt
		var n := rng.randf_range(-1.0, 1.0)
		var hp := n - hp_prev
		hp_prev = n
		var v := 0.0
		match effect:
			"capture_sneeze":
				# "Ah... aah... CHOO!": two rising breaths, a hissing "ch" and a round "oo".
				var f0 := 230.0
				if t < 0.28:
					f0 = lerpf(230.0, 265.0, t / 0.28)
				elif t < 0.7:
					f0 = lerpf(260.0, 370.0, (t - 0.3) / 0.4)
				else:
					f0 = lerpf(210.0, 150.0, clampf((t - 0.78) / 0.34, 0.0, 1.0))
				phase += TAU * f0 * dt
				lp += 0.2 * (n - lp)
				var ah1 := _segment(t, 0.02, 0.27)
				var ah2 := _segment(t, 0.31, 0.67)
				v += _vowel(phase, f0, 760.0, 1150.0) * (ah1 * 0.45 + ah2 * 0.65)
				v += lp * (ah1 * 0.25 + ah2 * 0.4)
				var ch := _segment(t, 0.71, 0.81)
				v += hp * ch * 1.6 + lp * ch * 0.8
				var oo := _segment(t, 0.77, 1.13)
				v += _vowel(phase, f0, 320.0, 860.0) * oo * 1.1 + lp * oo * exp(-(t - 0.77) * 6.0) * 0.6
			"capture_cannon":
				# A fizzing fuse, then BOOM with a cork-like pop on top.
				if t < 0.5:
					var crackle := 1.0 if rng.randf() < 0.012 else 0.0
					v = hp * (0.12 + 0.05 * sin(t * 90.0)) + hp * crackle * 0.3
				else:
					var c := t - 0.5
					phase += TAU * (48.0 + 70.0 * exp(-c * 16.0)) * dt
					lp += 0.05 * (n - lp)
					v = sin(phase) * exp(-c * 5.5) * 1.1 + n * exp(-c * 30.0) * 0.9 + lp * exp(-c * 4.0) * 1.2
					v += sin(TAU * lerpf(780.0, 260.0, minf(c / 0.06, 1.0)) * c) * exp(-c * 35.0) * 0.6
			"capture_giggle":
				# "Hee-hee-hee-hee": eight quick high syllables, each a breath and an "ee".
				for k in 8:
					var s := 0.02 + k * 0.155
					var c := t - s
					if c < 0.0 or c > 0.13:
						continue
					var env := _segment(c, 0.0, 0.13)
					v += hp * env * 0.35 * clampf(1.0 - c / 0.03, 0.0, 1.0)
					var f0 := (640.0 - k * 22.0) * (1.0 - 0.16 * c / 0.13) * (1.0 + 0.03 * sin(c * 180.0))
					v += sin(TAU * f0 * c) * env * 0.7 + sin(TAU * f0 * 2.0 * c) * env * 0.18 + sin(TAU * f0 * 4.0 * c) * env * 0.22
			"capture_clang":
				# The anvil lands: a heavy thud and long, slightly beating metal ring.
				phase += TAU * (75.0 - 30.0 * minf(t / 0.2, 1.0)) * dt
				v = sin(phase) * exp(-t * 10.0) * 0.9 + hp * exp(-t * 220.0) * 0.7
				var partials := [523.0, 1307.0, 2149.0, 3170.0, 4410.0]
				var gains := [0.55, 0.45, 0.35, 0.24, 0.14]
				for k in partials.size():
					var f: float = partials[k]
					v += (sin(TAU * f * t) + sin(TAU * (f + 3.0) * t)) * 0.5 * float(gains[k]) * exp(-t * (2.6 + k * 1.3))
			"capture_whistle":
				# A slide whistle that climbs and falls like the flight it follows.
				var u := t / duration
				var f := (900.0 + 1100.0 * sin(PI * u)) * (1.0 + 0.02 * sin(TAU * 6.0 * t))
				phase += TAU * f * dt
				v = (sin(phase) + 0.15 * sin(phase * 2.0)) * pow(sin(PI * u), 0.3) + hp * 0.05
			"capture_fall_whistle":
				# Something heavy dropping: a whistle gliding down.
				var u := t / duration
				var f := 2200.0 * pow(450.0 / 2200.0, u)
				phase += TAU * f * dt
				v = (sin(phase) + 0.12 * sin(phase * 2.0)) * clampf(t / 0.02, 0.0, 1.0) * clampf((duration - t) / 0.03, 0.0, 1.0)
			"capture_boing":
				# A spring: twangy tone that jumps up, then wobbles and dies away.
				var rise := minf(t / 0.06, 1.0)
				var f := lerpf(110.0, 160.0, rise) * (1.0 + 0.55 * exp(-t * 2.0)) * (1.0 + 0.22 * sin(TAU * 13.0 * t) * exp(-t * 2.5))
				phase += TAU * f * dt
				v = (sin(phase) + 0.35 * sin(phase * 3.0) + 0.15 * sin(phase * 5.0)) * exp(-t * 3.6) * clampf(t / 0.008, 0.0, 1.0)
			"capture_squeak":
				# A rubber toy squeak.
				var u := t / duration
				var f := 1500.0 + 900.0 * sin(PI * u)
				phase += TAU * f * dt
				v = (sin(phase) + 0.5 * sin(phase * 2.0)) * (0.75 + 0.25 * sin(TAU * 70.0 * t)) * sin(PI * u)
			"capture_pop":
				# A cork pop.
				v = sin(TAU * lerpf(900.0, 300.0, minf(t / 0.06, 1.0)) * t) * exp(-t * 30.0) + hp * exp(-t * 400.0) * 0.8
		out[i] = v
	return out


## Winning: trumpets with drums and a cymbal, and fireworks. All original, made here.
func _build_party_stream(effect: String) -> PackedFloat32Array:
	match effect:
		"win":
			# Up a chord, quickly: [start, length, note in Hz].
			return _brass([[0.0, 0.13, 523.25], [0.11, 0.13, 659.25], [0.22, 0.13, 783.99], [0.33, 0.62, 1046.5], [0.33, 0.62, 659.25]], [], 1.0)
		"victory":
			# Ta-ta-ta-taa, ta-taaa: the last chord rings out over drums and a cymbal.
			return _brass([
				[0.0, 0.14, 523.25], [0.16, 0.14, 523.25], [0.32, 0.14, 523.25],
				[0.48, 0.36, 783.99], [0.48, 0.36, 523.25],
				[0.86, 0.16, 659.25], [0.86, 0.16, 523.25],
				[1.04, 1.7, 1046.5], [1.04, 1.7, 783.99], [1.04, 1.7, 659.25], [1.04, 1.7, 523.25],
			], [0.0, 0.48, 1.04, 1.4, 1.58, 1.76], 3.0)
	var launch := effect == "firework_launch"
	var out := PackedFloat32Array()
	var frames := int(SAMPLE_RATE * (0.75 if launch else 1.7))
	out.resize(frames)
	var rng := RandomNumberGenerator.new()
	rng.seed = abs(hash(effect))
	var dt := 1.0 / float(SAMPLE_RATE)
	var phase := 0.0
	var lp := 0.0
	var pop := 0.0
	for i in frames:
		var t := i * dt
		var n := rng.randf_range(-1.0, 1.0)
		if launch:
			# A whistle climbing with a flutter, over the hiss of the rocket.
			var u := t / 0.75
			lp += 0.45 * (n - lp)
			phase += TAU * (lerpf(750.0, 2500.0, u) + 60.0 * sin(TAU * 26.0 * t)) * dt
			out[i] = (sin(phase) * 0.6 + (n - lp) * 0.35) * clampf(u / 0.15, 0.0, 1.0) * clampf((1.0 - u) / 0.12, 0.0, 1.0)
		else:
			# The crack, the boom with enough middle for a phone's speaker, then crackling sparks.
			lp += (0.06 + 0.4 * exp(-t * 14.0)) * (n - lp)
			phase += TAU * (55.0 + 150.0 * exp(-t * 16.0)) * dt
			var v := n * exp(-t * 90.0) * 0.6 + lp * exp(-t * 3.2) * 2.6 + sin(phase) * exp(-t * 4.0) * 0.9 + sin(phase * 3.0) * exp(-t * 7.0) * 0.5
			if t > 0.25 and rng.randf() < 0.0035:
				pop = rng.randf_range(0.3, 0.9) * clampf((1.7 - t) / 0.9, 0.0, 1.0)
			pop *= 0.985
			out[i] = v + n * pop
	return out


## Trumpets playing `notes` ([start, length, Hz]), with a drum at each of `drums` and a
## cymbal at the third one.
func _brass(notes: Array, drums: Array, duration: float) -> PackedFloat32Array:
	# One wave of a trumpet, read at different speeds: far quicker than adding up sines.
	var wave := PackedFloat32Array()
	wave.resize(1024)
	for i in 1024:
		for k in range(1, 9):
			wave[i] += sin(TAU * k * i / 1024.0) * [1.0, 0.8, 0.65, 0.45, 0.3, 0.2, 0.12, 0.08][k - 1] * 0.4
	var out := PackedFloat32Array()
	out.resize(int(SAMPLE_RATE * duration))
	for note in notes:
		var first := int(float(note[0]) * SAMPLE_RATE)
		var length := mini(int(float(note[1]) * SAMPLE_RATE), out.size() - first)
		var at := 0.0
		for i in length:
			var t := float(i) / SAMPLE_RATE
			var vibrato := 1.0 + 0.006 * sin(TAU * 5.5 * t) * clampf((t - 0.25) / 0.3, 0.0, 1.0)
			at += float(note[2]) * vibrato * 1024.0 / SAMPLE_RATE
			var shape := minf(t / 0.015, 1.0) * clampf(float(length - i) / (0.25 * length), 0.0, 1.0)
			out[first + i] += wave[int(at) & 1023] * shape * 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for d in drums.size():
		var first := int(float(drums[d]) * SAMPLE_RATE)
		var crash := d == 2
		var phase := 0.0
		var lp := 0.0
		for i in mini(int(SAMPLE_RATE * (1.6 if crash else 0.3)), out.size() - first):
			var t := float(i) / SAMPLE_RATE
			var n := rng.randf_range(-1.0, 1.0)
			phase += TAU * (110.0 + 90.0 * exp(-t * 30.0)) / SAMPLE_RATE
			lp += 0.3 * (n - lp)
			var v := sin(phase) * exp(-t * 11.0) * 0.6 + lp * exp(-t * 30.0) * 0.5
			if crash:
				v += (n - lp) * exp(-t * 3.0) * 0.35
			out[first + i] += v
	return out


## Envelope for a syllable from `start` to `end`: quick rise, round body, soft end.
static func _segment(t: float, start: float, end: float) -> float:
	if t <= start or t >= end:
		return 0.0
	var u := (t - start) / (end - start)
	return clampf(u / 0.12, 0.0, 1.0) * clampf((1.0 - u) / 0.3, 0.0, 1.0)


## One sample of a sung vowel: harmonics of the pitch, louder near the formants f1 and f2.
static func _vowel(phase: float, f0: float, f1: float, f2: float) -> float:
	var v := 0.0
	for k in range(1, 16):
		var fk := f0 * k
		if fk > 5000.0:
			break
		var g := 0.5 / pow(k, 1.5) + exp(-pow((fk - f1) / 150.0, 2.0)) + 0.6 * exp(-pow((fk - f2) / 220.0, 2.0))
		v += sin(phase * k) * g
	return v * 0.5


## A rifle shot: the supersonic crack, the muzzle blast and its low boom.
func _gunshot(t: float, n: float, hp: float) -> float:
	var crack := hp * exp(-t * 160.0) * 1.3
	var blast := n * exp(-t * 38.0) * 0.9
	var boom := sin(TAU * (55.0 + 40.0 * exp(-t * 18.0)) * t) * exp(-t * 7.5) * 0.9
	return crack + blast + boom


## Adds delayed, darker copies of the sound, like a shot echoing off far hills.
func _add_echo(dry: PackedFloat32Array, delays: Array, gains: Array) -> PackedFloat32Array:
	var wet := dry.duplicate()
	for k in delays.size():
		var offset := int(float(delays[k]) * SAMPLE_RATE)
		var lp := 0.0
		for i in range(offset, wet.size()):
			lp += 0.12 * (dry[i - offset] - lp)
			wet[i] += lp * float(gains[k])
	return wet


## Normalizes, gently saturates for loudness and packs the samples into a 16-bit stream.
## More `drive` is louder. The peak always lands at PEAK_LEVEL, so the sound gets louder but never clips.
func _to_stream(samples: PackedFloat32Array, drive: float = LOUDNESS_DRIVE) -> AudioStreamWAV:
	var peak := 0.001
	for v in samples:
		peak = maxf(peak, absf(v))
	var gain := 1.0 / peak
	var shape := PEAK_LEVEL / tanh(drive)
	var frames := samples.size()
	# Short fade-out so the end never clicks.
	var tail := mini(frames, int(SAMPLE_RATE * 0.02))
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	for i in frames:
		var v := tanh(samples[i] * gain * drive) * shape
		if i >= frames - tail:
			v *= float(frames - i) / float(tail)
		pcm.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm
	return stream
