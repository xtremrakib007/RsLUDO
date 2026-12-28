class_name SnlPlayback
extends RefCounted
## Plays Snakes & Ladders events on a match screen's board. Shared by the match on this
## phone and the online one.


static func play(screen: MatchScreen, board: SnlBoardView, state: SnlState, events: Array[GameEvent]) -> void:
	for event in events:
		if not screen.is_inside_tree():
			return
		var d := event.data
		match event.type:
			GameEvent.Type.PAWN_MOVED:
				await board.animate_walk(d["seat"], d["from"], d["to"])
			GameEvent.Type.LADDER_CLIMB:
				AudioManager.play_ladder()
				screen._show_banner("Ladder! Up to %d" % d["to"], Palette.ACCENT)
				await screen._wait(0.25)
				await board.animate_climb(d["seat"], d["to"])
			GameEvent.Type.SNAKE_SLIDE:
				AudioManager.play_snake()
				screen._show_banner("GULP! Down to %d" % d["to"], Palette.SNAKE_BODY)
				await board.animate_slide(d["seat"], d["from"], d["to"])
			GameEvent.Type.PLAYER_FINISHED:
				AudioManager.play_win()
				screen._show_banner("%s reached 100 - %s place!" % [screen._name(d["seat"]), MatchScreen.place_name(int(d.get("place", 1)))], Palette.seat_color(d["seat"]))
				Fx.confetti(screen, 2.2, 50)
				await CaptureAnimator.celebrate(board, board.pawn_node(d["seat"]), board.cell_size())
				await screen._wait(0.4)
			GameEvent.Type.EXTRA_TURN:
				screen._show_banner("Roll again!", Palette.ACCENT)
				await screen._wait(0.35)
			GameEvent.Type.NO_MOVES:
				screen._show_banner("Need exactly %d to reach 100" % (SnlBoard.LAST_SQUARE - state.position_of(d["seat"])), Palette.TEXT_MUTED)
				await screen._wait(0.8)
			GameEvent.Type.THREE_SIXES:
				screen._show_banner("Three sixes - turn over", Palette.TEXT_MUTED)
				await screen._wait(0.9)
	board.sync(state)


static func status_text(state: SnlState, seat: int) -> String:
	var square := state.position_of(seat)
	return "Square %d" % square if square > SnlState.OFF_BOARD else "At start"
