extends "res://tests/test_case.gd"
## Audio regression tests: all effects must synthesize valid PCM streams without
## relying on imported files, and mute/volume settings must remain controllable.

func test_all_game_effects_build_valid_wav_streams() -> void:
	var effects := ["ui", "dice_roll", "dice_land", "step", "capture_start", "capture_zap", "capture_slash", "capture_bonk", "capture_poof", "capture_launch", "step_land", "home", "ladder", "snake", "win"]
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
