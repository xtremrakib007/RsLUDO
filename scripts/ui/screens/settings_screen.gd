extends BaseScreen
## Functional local audio and display settings.

var _waiting_for_update_check := false
var _update_popup: UpdatePopup


func build() -> void:
	add_header("Settings")
	_add_language_section()
	content.add_child(UIKit.section_label("AUDIO"))
	var enabled := CheckBox.new()
	enabled.text = "Sound effects"
	enabled.button_pressed = AudioManager.sfx_enabled
	enabled.add_theme_font_size_override("font_size", 22)
	enabled.toggled.connect(AudioManager.set_sfx_enabled)
	content.add_child(_setting_card(enabled))
	var volume_row := VBoxContainer.new()
	volume_row.add_child(UIKit.label("Sound volume", 20))
	var volume := HSlider.new()
	volume.min_value = 0.0
	volume.max_value = 1.0
	volume.step = 0.05
	volume.value = AudioManager.sfx_volume
	volume.custom_minimum_size.y = 48
	volume.value_changed.connect(AudioManager.set_sfx_volume)
	volume_row.add_child(volume)
	content.add_child(_setting_card(volume_row))
	var test := UIKit.button("TEST SOUND", UIKit.ButtonKind.SECONDARY)
	test.pressed.connect(AudioManager.play_ui)
	content.add_child(test)
	content.add_child(UIKit.section_label("DISPLAY"))
	var effects := CheckBox.new()
	effects.text = "Full effects"
	effects.button_pressed = Fx.full()
	effects.add_theme_font_size_override("font_size", 22)
	effects.toggled.connect(_set_effects)
	var effects_box := VBoxContainer.new()
	effects_box.add_child(effects)
	effects_box.add_child(UIKit.label("Moving lights, shining buttons and more sparkles and confetti. Phones start with this off for the smoothest play.", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	content.add_child(_setting_card(effects_box))
	if Reminders.available() or InviteAlerts.available():
		_add_notifications_section()
	if Ads.available():
		_add_ads_section()
	if AppUpdates.supported():
		_add_updates_section()
	var note := UIKit.label("RsLUDO automatically scales its interface to your screen. Use your device's system display settings to change overall brightness.", 18, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	content.add_child(_setting_card(note))
	if not UIKit.privacy_url().is_empty():
		var privacy := UIKit.button("PRIVACY POLICY", UIKit.ButtonKind.GHOST, 56)
		privacy.pressed.connect(func() -> void: OS.shell_open(UIKit.privacy_url()))
		content.add_child(privacy)
	var reset := UIKit.button("RESET AUDIO SETTINGS", UIKit.ButtonKind.GHOST)
	reset.pressed.connect(_reset_audio)
	content.add_child(reset)

## English or Bangla, each written in its own letters.
func _add_language_section() -> void:
	content.add_child(UIKit.section_label("LANGUAGE"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	for code: String in Language.NAMES:
		var on := code == Language.current
		var button := UIKit.button(Language.NAMES[code], UIKit.ButtonKind.PRIMARY if on else UIKit.ButtonKind.SECONDARY, 56)
		button.name = "Language_" + code
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if code == "bn":
			button.add_theme_font_override("font", load(Language.FONTS[UIKit.TITLE_FONT_PATH]))
		button.pressed.connect(func() -> void:
			if code != Language.current:
				Language.choose(code)
				Reminders.refresh()
				InviteAlerts.refresh()
				SceneRouter.goto("settings"))
		row.add_child(button)
	content.add_child(row)


## Android app only: a switch for the daily-bonus reminders and one for friends' invites.
func _add_notifications_section() -> void:
	content.add_child(UIKit.section_label("NOTIFICATIONS"))
	var box := VBoxContainer.new()
	if Reminders.available():
		_add_switch(box, "Reminders", "Daily bonus reminders", "One a day at most, in the evening, when your bonus is waiting.", Reminders)
	if InviteAlerts.available():
		_add_switch(box, "InviteAlerts", "Friends' invites", "Friends can invite you when RS Ludo is closed. You need to be signed in.", InviteAlerts)
	content.add_child(_setting_card(box))


## `what` is Reminders or InviteAlerts: active(), turn_on(), turn_off() and a `changed` signal.
func _add_switch(box: VBoxContainer, id: String, text: String, note: String, what: Node) -> void:
	var toggle := CheckBox.new()
	toggle.name = id
	toggle.text = text
	toggle.button_pressed = what.active()
	toggle.add_theme_font_size_override("font_size", 22)
	toggle.toggled.connect(func(on: bool) -> void:
		if on:
			what.turn_on()
		else:
			what.turn_off())
	what.changed.connect(func() -> void:
		if not is_instance_valid(toggle):
			return
		if toggle.button_pressed and not what.active():
			show_toast("Allow notifications for RS Ludo in your phone's settings.")
		toggle.set_pressed_no_signal(what.active()))
	box.add_child(toggle)
	box.add_child(UIKit.label(note, 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))


## Ad privacy choices: Google's consent form, where the law asks for it (e.g. EEA, UK).
func _add_ads_section() -> void:
	content.add_child(UIKit.section_label("ADS"))
	var box := VBoxContainer.new()
	box.add_child(UIKit.label("Ads only show between matches, never during a turn, an online match or a cup. Videos are always your choice.", 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	var privacy := UIKit.button("AD PRIVACY CHOICES", UIKit.ButtonKind.SECONDARY, 52)
	privacy.name = "AdPrivacy"
	privacy.visible = Ads.privacy_options_required
	privacy.pressed.connect(Ads.show_privacy_options)
	Ads.privacy_options_changed.connect(func(required: bool) -> void:
		if is_instance_valid(privacy):
			privacy.visible = required)
	box.add_child(privacy)
	content.add_child(_setting_card(box))


## Test APK only: which build this is, and a button to look for a newer one.
func _add_updates_section() -> void:
	content.add_child(UIKit.section_label("UPDATES"))
	var box := VBoxContainer.new()
	box.add_child(UIKit.label("Test version, build %d. RS Ludo tells you on the Home screen when a newer one is out." % AppUpdates.current_build, 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	var check := UIKit.button("CHECK FOR UPDATES", UIKit.ButtonKind.SECONDARY, 52)
	check.name = "CheckUpdates"
	check.pressed.connect(_check_updates)
	box.add_child(check)
	content.add_child(_setting_card(box))


func _check_updates() -> void:
	_waiting_for_update_check = true
	if not AppUpdates.changed.is_connected(_on_updates_changed):
		AppUpdates.changed.connect(_on_updates_changed)
	AppUpdates.check(true)
	_on_updates_changed()


func _on_updates_changed() -> void:
	if not _waiting_for_update_check or AppUpdates.state == AppUpdates.State.CHECKING:
		return
	_waiting_for_update_check = false
	if AppUpdates.should_offer():
		if not is_instance_valid(_update_popup):
			_update_popup = UpdatePopup.new()
			add_child(_update_popup)
	elif AppUpdates.last_result == "failed":
		show_toast(AppUpdates.error_text)
	else:
		show_toast("You have the newest version.")


func _setting_card(child: Control) -> Control:
	var card := UIKit.card(Palette.PANEL, 20, 16)
	card.add_child(child)
	return card

func _set_effects(on: bool) -> void:
	Fx.set_full(on)
	show_toast("Full effects on. Turn them off if the game stutters." if on else "Light effects on: the smoothest play.")


func _reset_audio() -> void:
	AudioManager.set_sfx_enabled(true)
	AudioManager.set_sfx_volume(AudioManager.DEFAULT_SFX_VOLUME)
	SceneRouter.goto("settings")

func handle_back() -> void:
	if is_instance_valid(_update_popup):
		_update_popup.dismiss()
		return
	SceneRouter.goto("home")
