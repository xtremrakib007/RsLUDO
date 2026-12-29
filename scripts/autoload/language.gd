extends Node
## The app's language: English, or Bangla from assets/translations/bn.json (see PhraseBook).
## A phone set to Bangla starts in Bangla; the player's own choice in Settings wins.

signal changed

const SETTINGS_PATH := "user://language.cfg"
const NAMES := {"en": "English", "bn": "বাংলা"}
const FONTS := {
	UIKit.TITLE_FONT_PATH: "res://assets/fonts/BalooDa2-Bengali.ttf",
	UIKit.BODY_FONT_PATH: "res://assets/fonts/HindSiliguri-Bengali.ttf",
}

## Symbols the letter fonts lack (gear, tick, arrows), from DejaVu Sans. Browsers have no
## fonts of their own to fall back on and would show a box.
const SYMBOLS := "res://assets/fonts/Symbols.ttf"

var current := "en"
var _book: PhraseBook
## Held on to: a font nobody holds is loaded afresh by the next screen, without its Bangla letters.
var _fonts := {}


func _ready() -> void:
	var cfg := ConfigFile.new()
	var chosen := str(cfg.get_value("language", "code", "")) if cfg.load(SETTINGS_PATH) == OK else ""
	use(chosen if NAMES.has(chosen) else first_language(OS.get_locale_language()))


## Taken out before the engine shuts scripts down: it still lets go of its translations
## after that, which crashed the app as it closed.
func _exit_tree() -> void:
	if _book != null:
		TranslationServer.remove_translation(_book)
		_book = null


static func first_language(phone: String) -> String:
	return phone if NAMES.has(phone) else "en"


## The player's choice, kept for next time.
func choose(code: String) -> void:
	if not NAMES.has(code):
		return
	var cfg := ConfigFile.new()
	cfg.set_value("language", "code", code)
	cfg.save(SETTINGS_PATH)
	use(code)


func use(code: String) -> void:
	current = code
	if code == "bn" and _book == null:
		var phrases: JSON = load("res://assets/translations/bn.json")
		_book = PhraseBook.new()
		_book.locale = "bn"
		_book.load_phrases(phrases.data)
		TranslationServer.add_translation(_book)
	# Bangla letters come from their own fonts. English keeps its own line heights.
	for path: String in FONTS:
		var font := load(path) as FontFile
		if font != null:
			_fonts[path] = font
			var fallbacks: Array[Font] = []
			if code == "bn":
				fallbacks.append(load(FONTS[path]))
			fallbacks.append(load(SYMBOLS))
			fallbacks.append(ThemeDB.fallback_font)
			font.fallbacks = fallbacks
	TranslationServer.set_locale(code)
	changed.emit()


## For text that leaves the app or is measured or drawn by hand; labels and buttons
## translate themselves.
func say(text: String) -> String:
	return str(TranslationServer.translate(text))
