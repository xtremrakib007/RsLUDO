class_name TeamLudoMode
extends GameMode

const ID := "team_ludo"


func _init() -> void:
	id = ID
	title = "Team Ludo"
	tagline = "Two teams. Eight pawns. One victory."
	description = "Play 2 vs 2 with a teammate. Choose teams and Friendly Kill rules before the match. Your team wins when all eight pawns reach home."
	accent = Palette.ACCENT


func default_rules() -> LudoRulesConfig:
	return LudoRulesConfig.classic()


func rules_summary(config: MatchConfig) -> PackedStringArray:
	var lines := PackedStringArray([
		"Two teams of two players (four players total)",
		"Each player controls only their own four pawns",
		"Your team wins when all eight team pawns reach home",
		"Turn order stays clockwise; a player with all pawns home is skipped",
		"Friendly Kill: %s" % ("Enabled — teammates can capture each other" if config.friendly_kill else "Disabled — teammates are protected"),
		"Safe squares always protect pawns",
	])
	return lines
