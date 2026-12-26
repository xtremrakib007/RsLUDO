class_name EntryPicker
extends VBoxContainer
## FREE or a coin entry for matches against random players. Hidden while the server
## offers no coin tables. Your choice is kept in OnlineService.picked_entry.

signal picked(amount: int)

## False where entries do not apply (Team Up, friends, this phone).
var allowed := true
var _with_text: bool
var _count := 4
var _row: HBoxContainer
var _note: Label
var _chips: Dictionary = {}


func _init(with_text: bool = false) -> void:
	name = "EntryPicker"
	_with_text = with_text
	add_theme_constant_override("separation", 6)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 10)
	add_child(_row)
	_note = UIKit.label("", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true)
	_note.name = "EntryNote"
	_note.visible = with_text
	add_child(_note)
	_build()
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: refresh())


## How many players the note explains the prizes for.
func show_for(count: int) -> void:
	_count = count
	refresh()


func refresh() -> void:
	# An entry you can no longer pay (or a table that is gone) falls back to a free match.
	if not OnlineService.entry_problem(OnlineService.picked_entry).is_empty():
		OnlineService.picked_entry = 0
		picked.emit.call_deferred(0)
	if _chips.keys() != [0] + OnlineService.coin_entries:
		_build()
	visible = allowed and not OnlineService.coin_entries.is_empty()
	for amount in _chips:
		var on: bool = amount == OnlineService.picked_entry
		var normal := UIKit.raised_style(Color("2a3f8f") if on else Color("1a2a5e"), 20, false, 5)
		var down := UIKit.raised_style(Color("2a3f8f") if on else Color("1a2a5e"), 20, true, 5)
		if on:
			for style in [normal, down]:
				style.border_color = Palette.GOLD_TOP
				style.border_width = 3.0
		UIKit.style_raised_button(_chips[amount], normal, down)
	_note.text = note_text(OnlineService.picked_entry, _count)


## "Winner gets 1,500, second gets 500 back." and that coins are only for fun.
static func note_text(entry: int, count: int) -> String:
	if entry <= 0:
		return "Free match, or pick an entry to play for a prize."
	var prizes := Rewards.entry_prizes(entry, count)
	var text := "Winner gets %d coins" % int(prizes.first)
	if int(prizes.second) > 0:
		text += ", second gets %d back" % int(prizes.second)
	return text + ". Entries use coins earned by playing, never bought ones, and coins can't be cashed out."


func pick(amount: int) -> void:
	var problem := OnlineService.entry_problem(amount)
	if not problem.is_empty():
		var host: Node = self
		while host != null and not host is BaseScreen:
			host = host.get_parent()
		if host != null:
			(host as BaseScreen).show_toast(problem)
		return
	OnlineService.picked_entry = amount
	refresh()
	picked.emit(amount)


func _build() -> void:
	for child in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_chips.clear()
	for amount in [0] + OnlineService.coin_entries:
		var chip := Button.new()
		chip.name = "Entry%d" % amount
		chip.focus_mode = Control.FOCUS_NONE
		chip.custom_minimum_size = Vector2(0, 60)
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := HBoxContainer.new()
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 6)
		if amount > 0:
			var coin := UIKit.coin_icon(26)
			coin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(coin)
		row.add_child(UIKit.title("FREE" if amount == 0 else str(amount), 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
		UIKit.ignore_mouse_recursive(row)
		chip.add_child(row)
		chip.pressed.connect(pick.bind(amount))
		UIKit.add_press_feedback(chip)
		_row.add_child(chip)
		_chips[amount] = chip
	refresh.call_deferred()
