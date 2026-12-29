extends "res://tests/test_case.gd"
## Bangla: the phrase book, the switch, and that nothing in the list is broken.


func _book() -> PhraseBook:
	var book := PhraseBook.new()
	book.load_phrases({"Back": "ফিরে যান", "%s won %d coins": "{2} কয়েন জিতেছে {1}", "1st": "প্রথম", "%s place!": "{1} স্থান!", "Gold": "গোল্ড", "%s left": "{1} বাকি", "%d day%s": "{1} দিন", "Good.": "ভালো।"})
	return book


func test_phrases() -> void:
	var book := _book()
	assert_eq(book._translate("BACK"), "ফিরে যান", "capitals do not matter")
	assert_eq(book._translate("  Back"), "  ফিরে যান", "spaces stay")
	assert_eq(book._translate("Ana won 30 coins"), "30 কয়েন জিতেছে Ana", "another word order")
	assert_eq(book._translate("{2} won 30 coins"), "30 কয়েন জিতেছে {2}", "a name is never filled in")
	assert_eq(book._translate("1st place!"), "প্রথম স্থান!", "words inside a phrase")
	assert_eq(book._translate("1 day left"), "1 দিন বাকি")
	assert_eq(book._translate("Ana  •  3 days"), "Ana  •  3 দিন", "piece by piece")
	assert_eq(book._translate("1 day, or not"), "", "a plural takes only an s")
	assert_eq(book._translate("Good. Back"), "ভালো। ফিরে যান")
	assert_eq(book._translate("Something new"), "", "unknown text stays English")


func test_every_bangla_phrase_is_whole() -> void:
	var phrases: Dictionary = (load("res://assets/translations/bn.json") as JSON).data
	assert_true(phrases.size() > 900)
	var marks := RegEx.create_from_string("%[sd]|%\\.\\df|%0\\dd")
	var slots := RegEx.create_from_string("\\{(\\d)\\}")
	var stray := RegEx.create_from_string("%[sd{]")
	var font: Font = load(Language.FONTS[UIKit.TITLE_FONT_PATH])
	var body: Font = load(Language.FONTS[UIKit.BODY_FONT_PATH])
	for phrase: String in phrases:
		var said: String = phrases[phrase]
		assert_false(said.strip_edges().is_empty(), "empty: " + phrase)
		assert_true(stray.search(said) == null, "stray mark: " + said)
		for slot in slots.search_all(said):
			assert_true(int(slot.get_string(1)) <= marks.search_all(phrase).size(), "too many slots: " + phrase)
		for c in said:
			if c.unicode_at(0) >= 0x980 and c.unicode_at(0) <= 0x9ff:
				assert_true(font.has_char(c.unicode_at(0)) and body.has_char(c.unicode_at(0)), "no letter for " + c)


func test_switching_the_app() -> void:
	assert_eq(Language.current, "en")
	var label := Label.new()
	label.text = "3 matches played  •  2 wins"
	tree.root.add_child(label)
	Language.use("bn")
	assert_eq(label.atr(label.text), "3টি ম্যাচ খেলা  •  2 জয়")
	assert_eq(label.text, "3 matches played  •  2 wins", "the code still sees its own text")
	assert_eq(MatchChat._readable("Good luck!"), "শুভকামনা!")
	assert_eq(MatchChat._readable("Back"), "Back", "typed chat is left alone")
	var invite := Language.say(InviteLink.message_for("AB12CD34", "https://rsludo.com/?join=AB12CD34", false))
	assert_true(invite.contains("https://rsludo.com/?join=AB12CD34") and invite.contains("খেলো") and not invite.contains("Tap"), invite)
	for me: bool in [true, false]:
		var config := MatchConfig.create(ClassicMode.ID, 4)
		var message := WinCard.message(config, [0] as Array[int], me, "https://rsludo.com")
		assert_false(message.contains("won"), message)
	Language.use("en")
	assert_eq(label.atr(label.text), label.text)
	label.free()


func test_first_language() -> void:
	assert_eq(Language.first_language("bn"), "bn")
	assert_eq(Language.first_language("fr"), "en")


func test_the_apps_fonts_keep_their_bangla_letters() -> void:
	Language.use("bn")
	for path: String in Language.FONTS:
		assert_true(is_same((Language.get("_fonts") as Dictionary).get(path), load(path)), "held: " + path)
		assert_true((load(path) as FontFile).fallbacks.has(load(Language.FONTS[path])), "Bangla letters: " + path)
	Language.use("en")
	for path: String in Language.FONTS:
		assert_false((load(path) as FontFile).fallbacks.has(load(Language.FONTS[path])), "English as before: " + path)


## Computers and phones fill in missing symbols from their own fonts; browsers show a box.
func test_every_symbol_in_the_code_is_in_our_fonts() -> void:
	var server := TextServerManager.get_primary_interface()
	var ours: Array[Font] = [load(Language.SYMBOLS), ThemeDB.fallback_font]
	for file in _scripts("res://scripts"):
		for line in FileAccess.get_file_as_string(file).split("\n"):
			if line.strip_edges().begins_with("#"):
				continue
			for c in line:
				var code := c.unicode_at(0)
				if code <= 0xff or (code >= 0x980 and code <= 0x9ff):
					continue
				assert_true(ours.any(func(f: Font) -> bool: return server.font_has_char(f.get_rids()[0], code)), "%s in %s" % [c, file])


func _scripts(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".gd"):
			out.append(folder.path_join(file))
	for sub in DirAccess.get_directories_at(folder):
		out.append_array(_scripts(folder.path_join(sub)))
	return out
