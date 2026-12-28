extends "res://tests/test_case.gd"
## Audio regression tests: all effects must synthesize valid PCM streams without
## relying on imported files, and mute/volume settings must remain controllable.

func test_all_game_effects_build_valid_wav_streams() -> void:
	var effects := ["ui", "dice_roll", "dice_land", "step", "capture_start", "capture_sniper", "capture_bolt", "capture_hit", "capture_kick", "capture_whoosh", "capture_slash", "capture_bonk", "capture_fall", "capture_sneeze", "capture_cannon", "capture_giggle", "capture_clang", "capture_whistle", "capture_fall_whistle", "capture_boing", "capture_squeak", "capture_pop", "step_land", "home", "ladder", "snake", "win"]
	for effect in effects:
		var stream: AudioStreamWAV = AudioManager._build_stream(effect)
		assert_true(stream != null, "%s stream exists" % effect)
		assert_eq(stream.format, AudioStreamWAV.FORMAT_16_BITS, "%s uses PCM16" % effect)
		assert_eq(stream.mix_rate, 22050, "%s uses supported sample rate" % effect)
		assert_true(stream.data.size() > 1000, "%s contains audio samples" % effect)
		assert_eq(stream.data.size() % 2, 0, "%s sample data is aligned" % effect)


func test_dice_roll_loop_is_seamless_and_loops() -> void:
	var stream: AudioStreamWAV = AudioManager._build_dice_roll_loop()
	assert_true(stream.data.size() > 10000, "rolling loop contains enough PCM samples")
	assert_eq(stream.loop_mode, AudioStreamWAV.LOOP_FORWARD, "rolling sound loops continuously")
	assert_eq(stream.loop_begin, 0, "loop starts at first frame")
	assert_eq(stream.loop_end, stream.data.size() / 2, "loop ends at the final PCM frame")
	assert_eq(stream.data.size() % 2, 0, "loop sample data is aligned")


func test_audio_settings_can_be_muted_and_restored() -> void:
	var previous_enabled := AudioManager.sfx_enabled
	var previous_volume := AudioManager.sfx_volume
	AudioManager.set_sfx_enabled(false)
	assert_false(AudioManager.sfx_enabled, "mute disables sound effects")
	AudioManager.set_sfx_volume(0.4)
	assert_true(absf(AudioManager.sfx_volume - 0.4) < 0.001, "volume is clamped and applied")
	AudioManager.sfx_enabled = previous_enabled
	AudioManager.sfx_volume = previous_volume


func test_sniper_shot_has_a_loud_crack_and_an_echo_tail() -> void:
	var stream: AudioStreamWAV = AudioManager._build_stream("capture_sniper")
	var frames := stream.data.size() / 2
	assert_true(frames > 22050, "the shot rings out for more than a second")
	var start_peak := 0
	for i in 400:
		start_peak = maxi(start_peak, absi(stream.data.decode_s16(i * 2)))
	var echo_peak := 0
	var echo_start := int(0.28 * 22050)
	for i in range(echo_start, echo_start + 3000):
		echo_peak = maxi(echo_peak, absi(stream.data.decode_s16(i * 2)))
	assert_true(start_peak > 20000, "sharp, loud crack at the start")
	assert_true(echo_peak > 1500 and echo_peak < start_peak, "a quieter echo follows")


func test_effects_are_loud_but_never_clip() -> void:
	var effects := ["ui", "dice_land", "step", "step_land", "home", "ladder", "snake", "win", "victory", "firework_launch", "firework_boom", "capture_start", "capture_hit", "capture_bonk", "capture_sneeze", "capture_cannon", "capture_giggle", "capture_clang", "capture_whistle", "capture_fall_whistle", "capture_boing", "capture_squeak", "capture_pop"]
	for effect in effects:
		var stream: AudioStreamWAV = AudioManager._build_stream(effect)
		var peak := 0
		for i in stream.data.size() / 2:
			peak = maxi(peak, absi(stream.data.decode_s16(i * 2)))
		assert_true(peak > int(0.9 * 32767.0), "%s plays near full level" % effect)
		assert_true(peak < 32767, "%s stays below clipping" % effect)


func test_dice_roll_loop_is_louder_without_clipping() -> void:
	var stream: AudioStreamWAV = AudioManager._build_dice_roll_loop()
	var peak := 0
	for i in stream.data.size() / 2:
		peak = maxi(peak, absi(stream.data.decode_s16(i * 2)))
	assert_true(peak > 20000, "rolling dice are clearly audible")
	assert_true(peak < 32767, "rolling dice stay below clipping")


func test_master_bus_has_a_limiter_against_overlapping_sounds() -> void:
	var bus := AudioServer.get_bus_index("Master")
	var limiters := 0
	for i in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus, i) is AudioEffectHardLimiter:
			limiters += 1
	assert_eq(limiters, 1, "one limiter guards the master bus")
	AudioManager._ensure_master_limiter()
	assert_eq(AudioServer.get_bus_effect_count(bus), limiters, "adding the limiter again does not stack another one")


func test_default_volume_is_full() -> void:
	assert_true(absf(AudioManager.DEFAULT_SFX_VOLUME - 1.0) < 0.001, "new players start at full sound volume")


func _peak(stream: AudioStreamWAV, from_s: float, to_s: float) -> int:
	var peak := 0
	var last := mini(int(to_s * 22050), stream.data.size() / 2)
	for i in range(int(from_s * 22050), last):
		peak = maxi(peak, absi(stream.data.decode_s16(i * 2)))
	return peak


func test_sneeze_builds_up_then_lets_go_with_a_loud_choo() -> void:
	var stream: AudioStreamWAV = AudioManager._build_stream("capture_sneeze")
	var ah := _peak(stream, 0.05, 0.65)
	var choo := _peak(stream, 0.7, 0.9)
	var gap := _peak(stream, 0.675, 0.705)
	assert_true(ah > 3000, "the ah... is heard")
	assert_true(choo > ah, "the choo is the loudest part")
	assert_true(gap < choo / 3, "a short held breath before the choo")


func test_cannon_fizzes_then_booms() -> void:
	var stream: AudioStreamWAV = AudioManager._build_stream("capture_cannon")
	var fizz := _peak(stream, 0.0, 0.48)
	var boom := _peak(stream, 0.5, 0.7)
	assert_true(fizz > 1000, "the fuse fizzes")
	assert_true(boom > fizz, "the boom is louder than the fuse")


func test_giggle_is_a_run_of_separate_syllables() -> void:
	var stream: AudioStreamWAV = AudioManager._build_stream("capture_giggle")
	var syllables := 0
	for k in 8:
		var s := 0.02 + k * 0.155
		if _peak(stream, s + 0.03, s + 0.1) > 4000 and _peak(stream, s + 0.135, s + 0.15) < 2000:
			syllables += 1
	assert_eq(syllables, 8, "eight hee-hee syllables with little gaps")


func _loudness(effect: String) -> float:
	var stream: AudioStreamWAV = AudioManager._build_stream(effect)
	var sum := 0.0
	var frames := stream.data.size() / 2
	for i in frames:
		sum += pow(stream.data.decode_s16(i * 2) / 32767.0, 2.0)
	return sqrt(sum / frames)


func test_winning_is_louder_than_the_rest_of_the_game() -> void:
	var home := _loudness("home")
	assert_true(_loudness("win") > home * 1.3, "jingle %.2f, pawn home %.2f" % [_loudness("win"), home])
	assert_true(_loudness("victory") > home * 1.3, "fanfare %.2f, pawn home %.2f" % [_loudness("victory"), home])


func test_winning_sounds_are_made_during_the_match() -> void:
	AudioManager._cache.erase("firework_boom")
	AudioManager.prepare_victory()
	for i in 600:
		if AudioManager._preparing.is_empty():
			break
		await tree.process_frame
		OS.delay_msec(5)
	assert_true(AudioManager._preparing.is_empty() and AudioManager._cache.has("firework_boom"), "ready before the result screen")


func test_fireworks_go_up_burst_and_clean_up() -> void:
	var show := Fx.Fireworks.new()
	show.shells = 3
	show.sparks = 6
	show.size = Vector2(540, 1200)
	tree.root.add_child(show)
	show.set_process(false)
	var bursts := 0
	for i in 200:
		if show.is_queued_for_deletion():
			break
		show._process(0.05)
		for rocket in show._rockets:
			bursts = maxi(bursts, 1 if rocket.burst else 0)
			assert_true(rocket.to.x > 0.0 and rocket.to.x < 540.0, "bursts on the screen")
	assert_eq([show._sent, bursts], [3, 1])
	assert_true(show.is_queued_for_deletion(), "gone when the last spark fades")
