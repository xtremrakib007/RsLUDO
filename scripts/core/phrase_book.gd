class_name PhraseBook
extends Translation
## Turns the app's English into another language as it is shown, from a list of phrases
## (assets/translations). Labels and buttons keep their English text and ask for the
## translation when drawn, so screens need no changes for a new language.
##
## A phrase may hold %s and %d as in the code; its translation says {1}, {2}... for them in
## any order. Capitals do not matter. Text put together from several phrases is translated
## piece by piece, and what is not in the list stays as it is.

const CACHE_LIMIT := 1500

var _exact := {}
## [[RegEx, translation, a piece of the phrase that must be in the text]], the longest first.
var _patterns: Array = []
var _cache := {}
## Where a text may be put together, tried one after the other: lines, dots between facts,
## wide gaps, sentences, and what follows a colon.
var _joints: Array[RegEx] = [RegEx.create_from_string("\\n"), RegEx.create_from_string("\\s*•\\s*"), RegEx.create_from_string("\\s{2,}"),
	RegEx.create_from_string("(?<=[.!?…])\\s+"), RegEx.create_from_string("(?<=:)\\s+")]


func load_phrases(phrases: Dictionary) -> void:
	_exact = {}
	_patterns = []
	_cache = {}
	var marks := RegEx.create_from_string("%[sd]|%\\.\\df|%0\\dd")
	for phrase: String in phrases:
		var key := phrase.strip_edges().to_lower()
		if marks.search(key) == null:
			_exact[key] = str(phrases[phrase])
			continue
		var pattern := "(?i)^"
		var at := 0
		var literal := 0
		var longest := ""
		for mark in marks.search_all(key):
			var before := key.substr(at, mark.get_start() - at)
			var slot := "([-\\d.]+)"
			if mark.get_string() == "%s":
				# Right after a letter it is the s of a plural ("%d win%s").
				slot = "(s?)" if before.right(1) != before.right(1).to_upper() else "([^\\n•]*?)"
			pattern += _escape(before) + slot
			literal += before.length()
			longest = before if before.length() > longest.length() else longest
			at = mark.get_end()
		var rest := key.substr(at)
		pattern += _escape(rest) + "$"
		longest = rest if rest.length() > longest.length() else longest
		_patterns.append([RegEx.create_from_string(pattern), str(phrases[phrase]), longest, literal + rest.length()])
	_patterns.sort_custom(func(a: Array, b: Array) -> bool: return a[3] > b[3])


static func _escape(text: String) -> String:
	var out := ""
	for c in text:
		out += "\\" + c if c in "\\^$.|?*+()[]{}" else c
	return out


func _get_message(source: StringName, _context: StringName) -> StringName:
	var text := str(source)
	if not _cache.has(text):
		if _cache.size() >= CACHE_LIMIT:
			_cache.clear()
		_cache[text] = StringName(_translate(text))
	return _cache[text]


## The translation, or "" when nothing in the text is known.
func _translate(text: String) -> String:
	var whole := _phrase(text)
	if not whole.is_empty():
		return whole
	for joint in _joints:
		var gaps := joint.search_all(text)
		if gaps.is_empty():
			continue
		var out := ""
		var known := false
		var at := 0
		for i in gaps.size() + 1:
			var end := gaps[i].get_start() if i < gaps.size() else text.length()
			var piece := text.substr(at, end - at)
			var said := _translate(piece) if piece != text else ""
			known = known or not said.is_empty()
			out += piece if said.is_empty() else said
			if i < gaps.size():
				out += gaps[i].get_string()
				at = gaps[i].get_end()
		return out if known else ""
	return ""


func _phrase(text: String) -> String:
	var bare := text.strip_edges()
	var key := bare.to_lower()
	if key.is_empty():
		return ""
	var found := str(_exact.get(key, ""))
	if found.is_empty():
		for row: Array in _patterns:
			if not key.contains(row[2]):
				continue
			var hit: RegExMatch = (row[0] as RegEx).search(bare)
			if hit == null:
				continue
			found = row[1]
			# Filled in from marks no text can hold, so an argument is never filled in itself.
			for i in hit.get_group_count():
				found = found.replace("{%d}" % (i + 1), "\u0001%d\u0002" % (i + 1))
			for i in hit.get_group_count():
				var value := hit.get_string(i + 1)
				if found.contains("\u0001%d\u0002" % (i + 1)) and not value.is_valid_float():
					var said := _translate(value)
					value = value if said.is_empty() else said
				found = found.replace("\u0001%d\u0002" % (i + 1), value)
			break
	if found.is_empty():
		return ""
	var start := text.find(bare)
	return text.substr(0, start) + found + text.substr(start + bare.length())
