class_name PopupCard
extends Control
## A small card over the whole screen. A tap beside it or the back button closes it,
## and it moves up while the phone's keyboard is open.

## It was closed (by a button, a tap beside it or the back button).
signal closed

static var _open: Array[PopupCard] = []

var box: VBoxContainer
var _centre: CenterContainer


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Palette.OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			close())
	add_child(dim)
	_centre = CenterContainer.new()
	_centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_centre)
	var panel := UIKit.card(Color("12286a"), 28, 22)
	var style: GlossStyle = panel.get_theme_stylebox("panel")
	style.border_color = Color(Palette.GOLD_TOP, 0.8)
	style.border_width = 3.0
	panel.custom_minimum_size.x = 560
	_centre.add_child(panel)
	box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)


func _enter_tree() -> void:
	_open.append(self)
	# Narrow windows: the card keeps a margin on both sides.
	var width := get_parent_area_size().x
	if width > 100.0:
		(_centre.get_child(0) as Control).custom_minimum_size.x = minf(560.0, width - 40.0)


func _exit_tree() -> void:
	_open.erase(self)


func _ready() -> void:
	set_process(DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD))


func _process(_delta: float) -> void:
	var keyboard := DisplayServer.virtual_keyboard_get_height()
	var window_h := float(DisplayServer.window_get_size().y)
	_centre.offset_bottom = -keyboard * get_viewport_rect().size.y / window_h if keyboard > 0 and window_h > 0.0 else 0.0


func close() -> void:
	_open.erase(self)
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()
	closed.emit()
	queue_free()


func clear_box() -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func add_button(text: String, kind: int, action: Callable) -> Button:
	var b := UIKit.button(text, kind, 58)
	b.pressed.connect(action)
	box.add_child(b)
	return b


## Closes the popup on top; false when none is open (for the back button).
static func close_top() -> bool:
	if _open.is_empty():
		return false
	_open.back().close()
	return true
