class_name AvatarSwitch
extends HBoxContainer
## Two buttons that choose a male or female avatar for all your tokens.


func _init() -> void:
	name = "AvatarSwitch"
	add_theme_constant_override("separation", 10)
	AppState.token_changed.connect(_fill)
	_fill()


func _fill() -> void:
	for old in get_children():
		remove_child(old)
		old.queue_free()
	for choice in [["m", "MALE"], ["f", "FEMALE"]]:
		var chosen: bool = AppState.avatar == choice[0]
		var button := UIKit.button(choice[1], UIKit.ButtonKind.PRIMARY if chosen else UIKit.ButtonKind.SECONDARY, 54)
		button.name = "Avatar_" + str(choice[0])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func() -> void: AppState.use_avatar(choice[0]), CONNECT_DEFERRED)
		add_child(button)
