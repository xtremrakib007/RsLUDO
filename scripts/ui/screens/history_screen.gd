extends BaseScreen
## Recent locally completed match history.

func build() -> void:
	add_header("Match History")
	content.add_child(UIKit.label("%d matches played  •  %d wins" % [AppState.games_played, AppState.games_won], 19, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
	if AppState.match_history.is_empty():
		var empty := UIKit.card(Palette.PANEL, 22, 24)
		empty.add_child(UIKit.label("No completed matches yet. Finish a game and your results will appear here.", 19, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))
		content.add_child(empty)
	else:
		for entry in AppState.match_history:
			var card := UIKit.card(Palette.PANEL, 18, 16)
			var column := VBoxContainer.new()
			column.add_child(UIKit.title(str(entry.get("winner", "Player")) + " won", 22, Palette.ACCENT))
			var place := int(entry.get("place", 0))
			if place > 0:
				column.add_child(UIKit.label("You finished %s" % MatchScreen.place_name(place), 17, Palette.TEXT))
			column.add_child(UIKit.label("%s  •  %s players" % [str(entry.get("mode", "Game")), str(entry.get("players", 0))], 17, Palette.TEXT))
			var when := str(entry.get("date", ""))
			if int(entry.get("coins", 0)) > 0:
				when += "  •  +%d coins" % int(entry.coins)
			column.add_child(UIKit.label(when, 14, Palette.TEXT_MUTED))
			card.add_child(column)
			content.add_child(card)
	var clear := UIKit.button("CLEAR LOCAL HISTORY", UIKit.ButtonKind.GHOST)
	clear.pressed.connect(_clear)
	content.add_child(clear)

func _clear() -> void:
	AppState.clear_match_history()
	SceneRouter.goto("history")

func handle_back() -> void:
	SceneRouter.goto("home")
