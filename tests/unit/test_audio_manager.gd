extends "res://tests/test_case.gd"
## Audio regression tests: all effects must synthesize valid PCM streams without
## relying on imported files, and mute/volume settings must remain controllable.

func test_all_game_effects_build_valid_wav_streams() -> void:
	var effects := ["ui", "dice_roll", "dice_land", "step", "capture_start", "capture_sniper", "capture_bolt", "capture_hit", "capture_kick", "capture_whoosh", "capture_slash", "capture_bonk", "capture_fall", "step_land", "home", "ladder", "snake", "win"]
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
