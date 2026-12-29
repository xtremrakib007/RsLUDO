extends BaseScreen
## In-app rules reference for both shipped local game modes.

func build() -> void:
	add_header("How to Play")
	var lesson := UIKit.button("LEARN IN 1 MINUTE")
	lesson.name = "Lesson"
	lesson.pressed.connect(SceneRouter.goto.bind("tutorial"))
	content.add_child(lesson)
	if AppState.tutorial != AppState.Tutorial.DONE:
		content.add_child(UIKit.label("Play a short lesson on a real board and get %d coins." % Rewards.TUTORIAL_COINS, 17, Palette.GOLD_SOFT, HORIZONTAL_ALIGNMENT_CENTER, true))
	content.add_child(UIKit.title("CLASSIC LUDO", 25, Color("ffdc79")))
	_add_card("Goal", "Move all four of your pawns from your base, around the board and into your home column before your opponents.")
	_add_card("Leaving base", "Roll a 6 to bring a pawn onto its starting square. A pawn already on the track moves clockwise by the number rolled.")
	_add_card("Extra turns", "Rolling a 6 gives another roll. Capturing an opponent or reaching home also gives an extra roll when enabled by the match rules.")
	_add_card("Captures and safe squares", "Land on an opponent's unprotected square to send that pawn back to its base. Start squares and star squares are safe. Two pawns of one colour on a square are a pair: one pawn landing there cannot capture them and just shares the square, but bring a second pawn there and both are captured (1 vs 1 captures, 1 vs 2 cannot, 2 vs 2 captures).")
	_add_card("Winning", "Move all four pawns into the home area. An exact roll is required to finish.")
	content.add_child(UIKit.title("TEAM UP (2 VS 2)", 25, Color("5fe0d2")))
	_add_card("Teams", "Team Up is Classic Ludo for four players in two teams. Partners sit opposite each other: Red and Yellow play against Green and Blue. Turn it on with the TEAM UP button on the Classic Ludo screen, or tap TEAM UP on the home screen. Online, pick 4 PLAYERS ONLINE and TEAM UP 2 VS 2.")
	_add_card("Online with a friend", "On the Online screen tap TEAM UP with a friend to get a team code. Tap SHARE INVITE to send your friend a link (on WhatsApp or any chat) that opens your team, or your friend types the code on the Online screen (or you tap INVITE next to their name). When you are both there, tap FIND OPPONENTS: you two always play as partners, against two random players or another pair of friends. Tap CANCEL to wait again. If your partner leaves during the search, the search stops and you can share your code with someone else. TEAM UP 2 vs 2 puts you with a random partner.")
	_add_card("Partners", "You never capture your partner's pawns: landing on one just shares the square. Pawns of different colours never add up to a pair, so the two-pawn rule counts each colour on its own.")
	_add_card("Helping", "When all four of your pawns are home, you keep your turns and roll to move your partner's pawns instead.")
	_add_card("Winning together", "Your team wins when both partners have all eight pawns home. Online, if a player leaves before their own pawns are home, their team loses; a player whose pawns are already home can leave without costing the team.")
	content.add_child(UIKit.title("1 KILL WIN", 25, Color("ff8f8f")))
	_add_card("The first capture wins", "Everyone starts with one pawn on the board and three in base. Land on an opponent's pawn first and you win the match at once. Star and start squares are safe, and a pair can only be captured by two pawns. Bringing all four pawns home also wins. Play it online, with friends, or on this phone against friends and bots.")
	content.add_child(UIKit.title("SNAKES & LADDERS", 25, Color("72dca8")))
	_add_card("Goal", "Be the first player to reach square 100.")
	_add_card("Ladders", "Landing on the bottom of a ladder moves your pawn up to its top.")
	_add_card("Snakes", "Landing on a snake's head slides your pawn down to its tail. Passing over a snake does not trigger it.")
	_add_card("Exact finish", "You must roll the exact number needed to land on square 100.")
	content.add_child(UIKit.label("Some Classic Ludo rules can vary by match configuration. The rules shown in the game lobby take priority.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))

func _add_card(heading: String, description: String) -> void:
	var card := UIKit.card(Palette.PANEL, 18, 16)
	var column := VBoxContainer.new()
	column.add_child(UIKit.title(heading, 20))
	column.add_child(UIKit.label(description, 17, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true))
	card.add_child(column)
	content.add_child(card)

func handle_back() -> void:
	SceneRouter.goto("home")
