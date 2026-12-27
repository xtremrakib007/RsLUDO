class_name UpdatePopup
extends Control
## "New version ready" popup for the test APK (see AppUpdates). Shown on the Home
## and Settings screens only, never during a match. It follows AppUpdates' state:
## offer -> downloading (with progress) -> install, or a retry after a failure.

signal closed

var _box: VBoxContainer
var _progress_bar: ProgressBar
var _progress_label: Label
var _shown_state := -1
var _closing := false


func _ready() -> void:
	name = "UpdatePopup"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(centre)
	var panel := UIKit.card(Color("12286a"), 30, 26)
	var style: GlossStyle = panel.get_theme_stylebox("panel")
	style.border_color = Color(Palette.GOLD_TOP, 0.8)
	style.border_width = 3.0
	var width := get_parent_area_size().x if is_inside_tree() else 0.0
	panel.custom_minimum_size = Vector2(minf(540.0, width - 40.0) if width > 100.0 else 540.0, 0)
	centre.add_child(panel)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 14)
	panel.add_child(_box)
	AppUpdates.changed.connect(_refresh)
	_refresh()


func _process(_delta: float) -> void:
	if _progress_bar == null or not is_instance_valid(_progress_bar):
		return
	var done := AppUpdates.progress()
	_progress_bar.max_value = maxf(1.0, float(done.y))
	_progress_bar.value = float(done.x)
	_progress_label.text = UpdateCheck.progress_text(done.x, done.y)


## The player closed the popup (Later, or Back).
func dismiss() -> void:
	AppUpdates.later()
	_close()


func _close() -> void:
	if _closing:
		return
	_closing = true
	if AppUpdates.changed.is_connected(_refresh):
		AppUpdates.changed.disconnect(_refresh)
	closed.emit()
	queue_free()


func _refresh() -> void:
	if _closing:
		return
	if not AppUpdates.should_offer():
		_close()
		return
	# Rebuild only when the step changes, so the progress bar keeps its place.
	var step := AppUpdates.state * 2 + (1 if AppUpdates.needs_fresh_install() else 0)
	if step == _shown_state and AppUpdates.state != AppUpdates.State.READY:
		return
	_shown_state = step
	for child in _box.get_children():
		child.queue_free()
	_progress_bar = null
	_progress_label = null
	var offer := AppUpdates.offer
	var heading := "New version ready!"
	if AppUpdates.needs_fresh_install():
		heading = "New version: fresh install needed"
	var title := UIKit.title(heading, 32, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_color_override("font_outline_color", Color("5a3200"))
	title.add_theme_constant_override("outline_size", 6)
	_box.add_child(title)
	var art := CenterContainer.new()
	var rays := Fx.rays(Color(1.0, 0.86, 0.45, 0.30), 12)
	rays.custom_minimum_size = Vector2(130, 110)
	rays.reach_factor = 0.85
	art.add_child(rays)
	art.add_child(GameIcon.new(GameIcon.Kind.STAR, 80))
	_box.add_child(art)
	_text("RS Ludo build %d is out. You have build %d." % [int(offer.build), AppUpdates.current_build])
	if AppUpdates.needs_fresh_install():
		_fresh_install_body()
		return
	match AppUpdates.state:
		AppUpdates.State.DOWNLOADING:
			_progress_label = UIKit.label(UpdateCheck.progress_text(0, int(offer.size)), 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
			_box.add_child(_progress_label)
			_progress_bar = ProgressBar.new()
			_progress_bar.show_percentage = false
			_progress_bar.custom_minimum_size = Vector2(0, 16)
			_box.add_child(_progress_bar)
			_text("You can keep this screen open. It takes a minute or two on mobile data.")
			_button("CANCEL", "Cancel", UIKit.ButtonKind.GHOST, dismiss)
		AppUpdates.State.READY:
			if AppUpdates.installer_opened:
				_text("Tap Install on Android's screen. If you closed it, tap INSTALL again.")
			else:
				_text("Downloaded. Tap INSTALL, then tap Install on Android's screen.")
			_permission_hint()
			_error_line()
			_button("INSTALL", "Install", UIKit.ButtonKind.PRIMARY, func() -> void: AppUpdates.install())
			_button("LATER", "Later", UIKit.ButtonKind.GHOST, dismiss)
		AppUpdates.State.FAILED:
			_error_line()
			_button("TRY AGAIN", "Update", UIKit.ButtonKind.PRIMARY, AppUpdates.download)
			_button("LATER", "Later", UIKit.ButtonKind.GHOST, dismiss)
		_:
			_text("Tap UPDATE to download it (%s). Android then asks you to tap Install. Your coins, profile and settings stay." % UpdateCheck.megabytes(int(offer.size)))
			_permission_hint()
			_button("UPDATE", "Update", UIKit.ButtonKind.PRIMARY, AppUpdates.download)
			_button("LATER", "Later", UIKit.ButtonKind.GHOST, dismiss)


## Android asks once before an app may install updates; say so before it surprises them.
func _permission_hint() -> void:
	if AppUpdates.can_install_updates() == 1:
		return
	_text("The first time, Android asks you to allow installs from RS Ludo: tap Settings, turn on \"Allow from this source\", then go back.", Palette.GOLD_SOFT)


func _fresh_install_body() -> void:
	_text("This build has a new signing key, so Android can't install it over your copy. Sign in first so your progress is saved to your account, uninstall RS Ludo, then install the new APK from the download page.")
	var page := str(AppUpdates.offer.get("page_url", ""))
	if not page.is_empty():
		_button("OPEN DOWNLOAD PAGE", "OpenPage", UIKit.ButtonKind.PRIMARY, AppUpdates.open_download_page)
	_button("LATER", "Later", UIKit.ButtonKind.GHOST, dismiss)


func _error_line() -> void:
	if not AppUpdates.error_text.is_empty():
		_text(AppUpdates.error_text, Color("ff9b8a"))


func _text(value: String, color: Color = Palette.TEXT_MUTED) -> void:
	_box.add_child(UIKit.label(value, 17, color, HORIZONTAL_ALIGNMENT_CENTER, true))


func _button(label_text: String, node_name: String, kind: int, action: Callable) -> void:
	var b := UIKit.button(label_text, kind, 58 if kind == UIKit.ButtonKind.PRIMARY else 50)
	b.name = node_name
	b.pressed.connect(action)
	_box.add_child(b)
