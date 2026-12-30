extends BaseScreen
## The licences of what RS Ludo is built with. They ask for their text to come with the app.
## The board, pawns and sounds are the game's own (made in code), so they are not here.
## Texts stay in English: a translated licence is not the licence.

const FONTS := [
	["Fredoka", "res://assets/fonts/Fredoka-OFL.txt"],
	["Nunito", "res://assets/fonts/Nunito-OFL.txt"],
	["Baloo Da 2", "res://assets/fonts/BalooDa2-OFL.txt"],
	["Hind Siliguri", "res://assets/fonts/HindSiliguri-OFL.txt"],
	["DejaVu Sans (symbols)", "res://assets/fonts/Symbols-LICENSE.txt"],
]
const ENGINE := "Godot Engine"
const PARTS := "Parts of Godot Engine"
const ANDROID := "Android libraries"

## heading -> the box its text opens in.
var _boxes := {}


func build() -> void:
	add_header("Licenses")
	content.add_child(UIKit.label("RS Ludo is made with these free tools and fonts. Tap one to read its license.", 19, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	for heading in headings():
		var button := UIKit.button(heading, UIKit.ButtonKind.SECONDARY, 56)
		button.pressed.connect(toggle.bind(heading))
		content.add_child(button)
		var card := UIKit.card(Palette.PANEL, 18, 16)
		card.visible = false
		card.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 14)
		card.add_child(box)
		content.add_child(card)
		_boxes[heading] = box


static func headings() -> Array[String]:
	var out: Array[String] = [ENGINE, PARTS, ANDROID]
	for font: Array in FONTS:
		out.append(font[0])
	return out


## Opens a licence, or closes it. The text is made the first time it is opened.
func toggle(heading: String) -> void:
	var box: VBoxContainer = _boxes[heading]
	if box.get_child_count() == 0:
		for part in texts(heading):
			box.add_child(UIKit.label(part, 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
		_apply_visual_density(box)
	var card: Control = box.get_parent()
	card.visible = not card.visible


static func texts(heading: String) -> PackedStringArray:
	match heading:
		ENGINE:
			return ["This game uses Godot Engine, available under the following license:", Engine.get_license_text().strip_edges()]
		PARTS:
			return _engine_parts()
		ANDROID:
			return ["The Android app includes AndroidX and Kotlin libraries, copyright The Android Open Source Project and JetBrains s.r.o. and Kotlin contributors, under the Apache License 2.0, and Firebase Cloud Messaging, copyright Google LLC, under the same license, and Google's ads and consent libraries under Google's own terms.", str(Engine.get_license_info().get("Apache-2.0", ""))]
	for font: Array in FONTS:
		if font[0] == heading:
			return [FileAccess.get_file_as_string(font[1]).strip_edges()]
	return []


## Every library inside the engine with its copyright, then the licences they name.
static func _engine_parts() -> PackedStringArray:
	var out := PackedStringArray()
	for component: Dictionary in Engine.get_copyright_info():
		var lines := PackedStringArray([str(component.name)])
		for part: Dictionary in component.parts:
			for owner: String in part.copyright:
				lines.append("© " + owner)
			lines.append("License: " + str(part.license))
		out.append("\n".join(lines))
	var licences := Engine.get_license_info()
	for id: String in licences:
		out.append(id + "\n\n" + str(licences[id]).strip_edges())
	return out

func handle_back() -> void:
	SceneRouter.goto("about")
